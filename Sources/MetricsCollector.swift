import AppKit
import Darwin
import Foundation

/// Pure native Darwin/Mach/libproc telemetry collector.
/// Avoids spawning `top` or `ps` subprocesses so CPU/RAM overhead stays minimal.
final class MetricsCollector {
    private struct CPUTicks {
        let user: UInt64
        let system: UInt64
        let idle: UInt64
        let nice: UInt64
        var total: UInt64 { user &+ system &+ idle &+ nice }
    }

    private struct GroupHistory {
        var footprints: [UInt64] = []
        var highCPUStreak: Int = 0
    }

    private let myPID = getpid()
    private let timebase: mach_timebase_info_data_t
    private var prevSystemCPU: CPUTicks?
    private var prevProcCPUNs: [pid_t: UInt64] = [:]
    private var prevSampleTime: CFAbsoluteTime?
    private var history: [String: GroupHistory] = [:]
    private let maxHistorySamples = 20

    init() {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        if info.denom == 0 {
            info.numer = 1
            info.denom = 1
        }
        self.timebase = info
    }

    func sample(frontmostBundleID: String?) -> SystemSnapshot {
        let nowAbs = CFAbsoluteTimeGetCurrent()
        let elapsed = prevSampleTime.map { max(nowAbs - $0, 0.25) } ?? 1.0
        prevSampleTime = nowAbs

        let memory = readMemory()
        let cpu = readCPU()
        let runningApps = NSWorkspace.shared.runningApplications
        let appByPID = Dictionary(
            runningApps.filter { $0.processIdentifier > 0 }.map { ($0.processIdentifier, $0) },
            uniquingKeysWith: { first, _ in first })

        let (samples, selfOverhead) = readProcesses(
            elapsed: elapsed,
            appByPID: appByPID,
            frontmostBundleID: frontmostBundleID)

        let groups = groupAndDetect(
            samples: samples,
            totalRAM: memory.totalBytes,
            memoryPressure: memory.pressure)

        let byMem = groups.sorted { $0.totalFootprintBytes > $1.totalFootprintBytes }
        let byCPU = groups.sorted { $0.totalCPUPercent > $1.totalCPUPercent }
        let byPressure = groups.sorted { a, b in
            if a.severity.rank != b.severity.rank { return a.severity.rank > b.severity.rank }
            let scoreA = pressureScore(a, totalRAM: memory.totalBytes)
            let scoreB = pressureScore(b, totalRAM: memory.totalBytes)
            return scoreA > scoreB
        }

        let alerts = buildAlerts(from: byPressure)

        return SystemSnapshot(
            timestamp: Date(),
            memory: memory,
            cpu: cpu,
            groupsByMemory: Array(byMem.prefix(20)),
            groupsByCPU: Array(byCPU.prefix(20)),
            groupsByPressure: Array(byPressure.prefix(20)),
            alerts: alerts,
            trackedProcessCount: samples.count,
            selfOverhead: selfOverhead)
    }

    // MARK: - Memory & Swap

    private func readMemory() -> MemorySnapshot {
        let total = ProcessInfo.processInfo.physicalMemory
        var vm = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &vm) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }

        let pageSize = UInt64(vm_kernel_page_size)
        var appBytes: UInt64 = 0
        var wiredBytes: UInt64 = 0
        var compressedBytes: UInt64 = 0
        var usedBytes: UInt64 = 0
        var freeBytes: UInt64 = 0

        if kr == KERN_SUCCESS {
            let internalPages = UInt64(vm.internal_page_count)
            let purgeablePages = UInt64(vm.purgeable_count)
            let appPages = internalPages > purgeablePages ? (internalPages - purgeablePages) : 0
            appBytes = appPages * pageSize
            wiredBytes = UInt64(vm.wire_count) * pageSize
            compressedBytes = UInt64(vm.compressor_page_count) * pageSize
            usedBytes = min(appBytes + wiredBytes + compressedBytes, total)
            freeBytes = total > usedBytes ? total - usedBytes : 0
        }

        var xsw = xsw_usage()
        var xswSize = MemoryLayout<xsw_usage>.stride
        var swapUsed: UInt64 = 0
        var swapTotal: UInt64 = 0
        if sysctlbyname("vm.swapusage", &xsw, &xswSize, nil, 0) == 0 {
            swapUsed = xsw.xsu_used
            swapTotal = xsw.xsu_total
        }

        var pressureLevel: Int32 = 1
        var pSize = MemoryLayout<Int32>.stride
        _ = sysctlbyname("kern.memorystatus_vm_pressure_level", &pressureLevel, &pSize, nil, 0)

        return MemorySnapshot(
            totalBytes: total,
            usedBytes: usedBytes,
            appBytes: appBytes,
            wiredBytes: wiredBytes,
            compressedBytes: compressedBytes,
            freeBytes: freeBytes,
            swapUsedBytes: swapUsed,
            swapTotalBytes: swapTotal,
            kernelPressureLevel: pressureLevel)
    }

    // MARK: - CPU & Thermal

    private func readCPU() -> CPUSnapshot {
        var loadInfo = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &loadInfo) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, intPtr, &count)
            }
        }

        var userPct = 0.0
        var sysPct = 0.0
        var idlePct = 100.0

        if kr == KERN_SUCCESS {
            let current = CPUTicks(
                user: UInt64(loadInfo.cpu_ticks.0),
                system: UInt64(loadInfo.cpu_ticks.1),
                idle: UInt64(loadInfo.cpu_ticks.2),
                nice: UInt64(loadInfo.cpu_ticks.3))
            if let prev = prevSystemCPU {
                let dUser = current.user &- prev.user
                let dSys = current.system &- prev.system
                let dIdle = current.idle &- prev.idle
                let dNice = current.nice &- prev.nice
                let dTotal = dUser &+ dSys &+ dIdle &+ dNice
                if dTotal > 0 {
                    userPct = Double(dUser &+ dNice) / Double(dTotal) * 100.0
                    sysPct = Double(dSys) / Double(dTotal) * 100.0
                    idlePct = Double(dIdle) / Double(dTotal) * 100.0
                }
            }
            prevSystemCPU = current
        }

        var loads = [Double](repeating: 0, count: 3)
        _ = getloadavg(&loads, 3)

        return CPUSnapshot(
            userPercent: userPct,
            systemPercent: sysPct,
            idlePercent: idlePct,
            load1: loads[0],
            load5: loads[1],
            load15: loads[2],
            coreCount: max(ProcessInfo.processInfo.processorCount, 1),
            thermal: ThermalStatus(from: ProcessInfo.processInfo.thermalState))
    }

    // MARK: - Processes

    private func readProcesses(
        elapsed: Double,
        appByPID: [pid_t: NSRunningApplication],
        frontmostBundleID: String?
    ) -> ([ProcessSample], SelfOverhead) {
        let estimated = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard estimated > 0 else { return ([], .empty) }
        let capacity = Int(estimated) / MemoryLayout<pid_t>.stride + 64
        var pids = [pid_t](repeating: 0, count: capacity)
        let bytesFilled = proc_listpids(
            UInt32(PROC_ALL_PIDS), 0, &pids, Int32(capacity * MemoryLayout<pid_t>.stride))
        let count = max(Int(bytesFilled) / MemoryLayout<pid_t>.stride, 0)

        var nextCPUNs: [pid_t: UInt64] = [:]
        nextCPUNs.reserveCapacity(count)

        var samples: [ProcessSample] = []
        samples.reserveCapacity(count)
        var selfOverhead = SelfOverhead.empty

        var pathBuf = [CChar](repeating: 0, count: 4096)
        var nameBuf = [CChar](repeating: 0, count: 256)

        for i in 0..<count {
            let pid = pids[i]
            if pid <= 0 { continue }

            var rusage = rusage_info_v4()
            let rusageRC = withUnsafeMutablePointer(to: &rusage) { ptr in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rPtr in
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, rPtr)
                }
            }

            var footprint: UInt64 = 0
            var totalCPUNs: UInt64 = 0

            if rusageRC == 0 {
                footprint = rusage.ri_phys_footprint
                let rawTicks = rusage.ri_user_time &+ rusage.ri_system_time
                totalCPUNs = ticksToNanos(rawTicks)
            } else {
                var taskInfo = proc_taskinfo()
                let infoSize = Int32(MemoryLayout<proc_taskinfo>.stride)
                let rc = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &taskInfo, infoSize)
                if rc != infoSize { continue }
                footprint = taskInfo.pti_resident_size
                totalCPUNs = ticksToNanos(taskInfo.pti_total_user &+ taskInfo.pti_total_system)
            }

            nextCPUNs[pid] = totalCPUNs
            var cpuPct = 0.0
            if let prevNs = prevProcCPUNs[pid], totalCPUNs >= prevNs {
                let deltaNs = Double(totalCPUNs - prevNs)
                cpuPct = (deltaNs / (elapsed * 1_000_000_000.0)) * 100.0
            }

            if pid == myPID {
                selfOverhead = SelfOverhead(footprintBytes: footprint, cpuPercent: cpuPct)
            }

            // Skip negligible idle micro-processes to keep grouping fast and clean.
            if footprint < 4 * 1_048_576 && cpuPct < 0.5 && pid != myPID { continue }

            let running = appByPID[pid]
            let pathLen = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
            let execPath = pathLen > 0 ? String(cString: pathBuf) : nil

            let procName: String
            if let localized = running?.localizedName, !localized.isEmpty {
                procName = localized
            } else {
                let nLen = proc_name(pid, &nameBuf, UInt32(nameBuf.count))
                if nLen > 0 {
                    procName = String(cString: nameBuf)
                } else if let execPath {
                    procName = (execPath as NSString).lastPathComponent
                } else {
                    procName = "pid-\(pid)"
                }
            }

            let resolved = resolveAppGroup(
                procName: procName,
                execPath: execPath,
                runningApp: running)

            let isFrontmost: Bool = {
                if let frontmostBundleID, let bid = running?.bundleIdentifier, bid == frontmostBundleID {
                    return true
                }
                if let frontmostBundleID, resolved.groupKey == frontmostBundleID {
                    return true
                }
                return running?.isActive ?? false
            }()

            let isProtected = pid <= 1 || pid == myPID || Self.protectedNames.contains(resolved.displayName)

            samples.append(ProcessSample(
                pid: pid,
                name: procName,
                groupKey: resolved.groupKey,
                displayName: resolved.displayName,
                bundlePath: resolved.bundlePath,
                footprintBytes: footprint,
                cpuPercent: cpuPct,
                isBackground: !isFrontmost,
                isSelf: pid == myPID,
                isProtected: isProtected))
        }

        prevProcCPUNs = nextCPUNs
        return (samples, selfOverhead)
    }

    private func ticksToNanos(_ ticks: UInt64) -> UInt64 {
        if timebase.numer == timebase.denom { return ticks }
        return (ticks / UInt64(timebase.denom)) &* UInt64(timebase.numer)
    }

    private func resolveAppGroup(
        procName: String,
        execPath: String?,
        runningApp: NSRunningApplication?
    ) -> (groupKey: String, displayName: String, bundlePath: String?) {
        if let appPath = extractTopAppBundlePath(from: execPath) {
            let name = ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension
            let key = runningApp?.bundleIdentifier ?? "app:\(appPath)"
            return (key, name.isEmpty ? procName : name, appPath)
        }
        if let bundleURL = runningApp?.bundleURL, bundleURL.pathExtension == "app" {
            let name = runningApp?.localizedName
                ?? ((bundleURL.lastPathComponent as NSString).deletingPathExtension)
            let key = runningApp?.bundleIdentifier ?? "app:\(bundleURL.path)"
            return (key, name, bundleURL.path)
        }
        return ("proc:\(procName)", procName, nil)
    }

    /// Walks an executable path and returns the outermost `.app` bundle path,
    /// so Helper/Renderer/GPU subprocesses inside `Foo.app/Contents/Frameworks/...`
    /// group cleanly under `Foo.app`.
    func extractTopAppBundlePath(from path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        let components = (path as NSString).pathComponents
        var built = ""
        for part in components {
            if part == "/" {
                built = "/"
            } else {
                built = (built as NSString).appendingPathComponent(part)
            }
            if part.hasSuffix(".app") {
                return built
            }
        }
        return nil
    }

    // MARK: - Grouping & Leak/Hog Detection

    func groupAndDetect(
        samples: [ProcessSample],
        totalRAM: UInt64,
        memoryPressure: PressureLevel
    ) -> [AppGroup] {
        var grouped: [String: [ProcessSample]] = [:]
        for s in samples {
            grouped[s.groupKey, default: []].append(s)
        }

        // Prune history for exited groups.
        let activeKeys = Set(grouped.keys)
        history = history.filter { activeKeys.contains($0.key) }

        var result: [AppGroup] = []
        result.reserveCapacity(grouped.count)

        for (key, items) in grouped {
            guard let first = items.first else { continue }
            let totalMem = items.reduce(UInt64(0)) { $0 &+ $1.footprintBytes }
            let totalCPU = items.reduce(0.0) { $0 + $1.cpuPercent }
            let isBg = items.allSatisfy { $0.isBackground }
            let isProtected = items.contains(where: { $0.isProtected || $0.isSelf })
            let bundlePath = items.compactMap(\.bundlePath).first

            var entry = history[key] ?? GroupHistory()
            entry.footprints.append(totalMem)
            if entry.footprints.count > maxHistorySamples {
                entry.footprints.removeFirst(entry.footprints.count - maxHistorySamples)
            }
            if totalCPU >= 120.0 {
                entry.highCPUStreak += 1
            } else {
                entry.highCPUStreak = 0
            }
            history[key] = entry

            let delta: Int64 = {
                guard let earliest = entry.footprints.first, entry.footprints.count >= 2 else { return 0 }
                return Int64(bitPattern: totalMem) - Int64(bitPattern: earliest)
            }()

            let alerts = Self.evaluateAlerts(
                footprints: entry.footprints,
                totalMem: totalMem,
                totalCPU: totalCPU,
                highCPUStreak: entry.highCPUStreak,
                isBackground: isBg,
                isProtected: isProtected,
                totalRAM: totalRAM,
                memoryPressure: memoryPressure)

            result.append(AppGroup(
                id: key,
                displayName: first.displayName,
                bundlePath: bundlePath,
                pids: items.map(\.pid),
                totalFootprintBytes: totalMem,
                totalCPUPercent: totalCPU,
                footprintDeltaBytes: delta,
                isBackground: isBg,
                alerts: alerts,
                canQuit: !isProtected,
                canRestart: !isProtected && bundlePath != nil))
        }

        return result
    }

    static func evaluateAlerts(
        footprints: [UInt64],
        totalMem: UInt64,
        totalCPU: Double,
        highCPUStreak: Int,
        isBackground: Bool,
        isProtected: Bool,
        totalRAM: UInt64,
        memoryPressure: PressureLevel
    ) -> [HogKind] {
        guard !isProtected else { return [] }
        var alerts: [HogKind] = []

        // 1. Runaway leak: sustained monotonic or steep memory growth across rolling window.
        if footprints.count >= 5, let first = footprints.first, let last = footprints.last, last > first {
            let growth = last - first
            let monotonicSteps = zip(footprints, footprints.dropFirst()).filter { $1 >= $0 }.count
            let mostlyGrowing = monotonicSteps >= footprints.count - 2
            let steepGrowth = growth >= 150 * 1_048_576
            let steadyLeak = mostlyGrowing && growth >= 80 * 1_048_576 && last >= 256 * 1_048_576
            if steepGrowth || steadyLeak {
                alerts.append(.runawayLeak)
            }
        }

        // 2. Heavy memory hog.
        let ramShare = totalRAM > 0 ? Double(totalMem) / Double(totalRAM) : 0
        let highThreshold = memoryPressure.rank >= PressureLevel.elevated.rank ? 0.20 : 0.30
        if ramShare >= highThreshold || (memoryPressure.rank >= PressureLevel.high.rank && totalMem >= 4 * 1_073_741_824) {
            alerts.append(.memoryHog)
        }

        // 3. Sustained CPU hog.
        if highCPUStreak >= 2 && totalCPU >= 120.0 {
            alerts.append(.cpuHog)
        }

        // 4. Heavy background hog (inactive app consuming heavy RAM or CPU).
        if isBackground && alerts.isEmpty {
            if totalMem >= 2 * 1_073_741_824 || totalCPU >= 80.0 {
                alerts.append(.backgroundHog)
            }
        }

        return alerts
    }

    private func pressureScore(_ group: AppGroup, totalRAM: UInt64) -> Double {
        let memScore = totalRAM > 0 ? (Double(group.totalFootprintBytes) / Double(totalRAM)) * 100.0 : 0
        let cpuScore = group.totalCPUPercent * 0.25
        let alertBonus = Double(group.alerts.count) * 40.0
        return memScore + cpuScore + alertBonus
    }

    private func buildAlerts(from groups: [AppGroup]) -> [HogAlert] {
        var list: [HogAlert] = []
        for g in groups where g.hasAlert {
            guard let primary = g.alerts.first else { continue }
            let detail: String
            switch primary {
            case .runawayLeak:
                detail = "\(Fmt.bytes(g.totalFootprintBytes)) (\(Fmt.signedDeltaBytes(g.footprintDeltaBytes)) recent)"
            case .memoryHog:
                detail = "\(Fmt.bytes(g.totalFootprintBytes)) physical RAM"
            case .cpuHog:
                detail = "\(Fmt.percent(g.totalCPUPercent)) sustained CPU"
            case .backgroundHog:
                detail = "Background: \(Fmt.bytes(g.totalFootprintBytes)) · \(Fmt.percent(g.totalCPUPercent)) CPU"
            }
            list.append(HogAlert(
                id: "\(g.id)-\(primary.rawValue)",
                groupID: g.id,
                appName: g.displayName,
                kind: primary,
                detail: detail,
                severity: g.severity))
        }
        return Array(list.prefix(5))
    }

    private static let protectedNames: Set<String> = [
        "kernel_task", "launchd", "WindowServer", "loginwindow", "ResourceMonitor", "Resource Monitor"
    ]
}
