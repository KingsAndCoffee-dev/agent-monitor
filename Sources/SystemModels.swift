import AppKit
import Foundation

enum PressureLevel: String, Codable, Equatable, CaseIterable {
    case normal = "Normal"
    case elevated = "Elevated"
    case high = "High"
    case critical = "Critical"

    var rank: Int {
        switch self {
        case .normal: return 0
        case .elevated: return 1
        case .high: return 2
        case .critical: return 3
        }
    }

    static func worst(_ levels: PressureLevel...) -> PressureLevel {
        levels.max(by: { $0.rank < $1.rank }) ?? .normal
    }
}

enum ThermalStatus: String, Equatable {
    case nominal = "Nominal"
    case fair = "Warm"
    case serious = "Throttled"
    case critical = "Critical"

    var isThrottled: Bool { self == .serious || self == .critical }

    var pressure: PressureLevel {
        switch self {
        case .nominal: return .normal
        case .fair: return .elevated
        case .serious: return .high
        case .critical: return .critical
        }
    }

    init(from state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .nominal
        }
    }
}

struct MemorySnapshot: Equatable {
    let totalBytes: UInt64
    let usedBytes: UInt64
    let appBytes: UInt64
    let wiredBytes: UInt64
    let compressedBytes: UInt64
    let freeBytes: UInt64
    let swapUsedBytes: UInt64
    let swapTotalBytes: UInt64
    let kernelPressureLevel: Int32

    var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(max(Double(usedBytes) / Double(totalBytes), 0), 1)
    }

    var swapFraction: Double {
        guard swapTotalBytes > 0 else { return 0 }
        return min(max(Double(swapUsedBytes) / Double(swapTotalBytes), 0), 1)
    }

    var pressure: PressureLevel {
        if kernelPressureLevel >= 4 || usedFraction >= 0.92 || swapUsedBytes >= 8 * 1_073_741_824 {
            return .critical
        }
        if kernelPressureLevel >= 2 || usedFraction >= 0.82 || swapUsedBytes >= 4 * 1_073_741_824 {
            return .high
        }
        if usedFraction >= 0.70 || swapUsedBytes >= 1 * 1_073_741_824 {
            return .elevated
        }
        return .normal
    }

    static let empty = MemorySnapshot(
        totalBytes: 0, usedBytes: 0, appBytes: 0, wiredBytes: 0,
        compressedBytes: 0, freeBytes: 0, swapUsedBytes: 0, swapTotalBytes: 0,
        kernelPressureLevel: 1)
}

struct CPUSnapshot: Equatable {
    let userPercent: Double
    let systemPercent: Double
    let idlePercent: Double
    let load1: Double
    let load5: Double
    let load15: Double
    let coreCount: Int
    let thermal: ThermalStatus

    var totalPercent: Double { min(max(userPercent + systemPercent, 0), 100) }

    var pressure: PressureLevel {
        var base: PressureLevel = .normal
        if totalPercent >= 90 || load1 >= Double(coreCount) * 1.6 {
            base = .critical
        } else if totalPercent >= 75 || load1 >= Double(coreCount) * 1.1 {
            base = .high
        } else if totalPercent >= 55 || load1 >= Double(coreCount) * 0.8 {
            base = .elevated
        }
        return PressureLevel.worst(base, thermal.pressure)
    }

    static let empty = CPUSnapshot(
        userPercent: 0, systemPercent: 0, idlePercent: 100,
        load1: 0, load5: 0, load15: 0, coreCount: 1, thermal: .nominal)
}

enum HogKind: String, Equatable, Hashable {
    case runawayLeak = "Leak"
    case memoryHog = "RAM Hog"
    case cpuHog = "CPU Hog"
    case backgroundHog = "BG Hog"

    var isSevere: Bool { self == .runawayLeak || self == .memoryHog }
}

struct HogAlert: Identifiable, Equatable {
    let id: String
    let groupID: String
    let appName: String
    let kind: HogKind
    let detail: String
    let severity: PressureLevel
}

struct ProcessSample: Equatable {
    let pid: pid_t
    let name: String
    let groupKey: String
    let displayName: String
    let bundlePath: String?
    let footprintBytes: UInt64
    let cpuPercent: Double
    let isBackground: Bool
    let isSelf: Bool
    let isProtected: Bool
}

struct AppGroup: Identifiable, Equatable {
    let id: String
    let displayName: String
    let bundlePath: String?
    let pids: [pid_t]
    let totalFootprintBytes: UInt64
    let totalCPUPercent: Double
    let footprintDeltaBytes: Int64
    let isBackground: Bool
    let alerts: [HogKind]
    let canQuit: Bool
    let canRestart: Bool

    var processCount: Int { pids.count }
    var hasAlert: Bool { !alerts.isEmpty }
    var severity: PressureLevel {
        if alerts.contains(.runawayLeak) || alerts.contains(.memoryHog) { return .critical }
        if alerts.contains(.cpuHog) || alerts.contains(.backgroundHog) { return .high }
        return .normal
    }
}

struct SelfOverhead: Equatable {
    let footprintBytes: UInt64
    let cpuPercent: Double

    static let empty = SelfOverhead(footprintBytes: 0, cpuPercent: 0)
}

struct SystemSnapshot: Equatable {
    let timestamp: Date
    let memory: MemorySnapshot
    let cpu: CPUSnapshot
    let groupsByMemory: [AppGroup]
    let groupsByCPU: [AppGroup]
    let groupsByPressure: [AppGroup]
    let alerts: [HogAlert]
    let trackedProcessCount: Int
    let selfOverhead: SelfOverhead

    var overallPressure: PressureLevel {
        let alertLevel: PressureLevel = alerts.contains(where: { $0.severity == .critical })
            ? .critical
            : (!alerts.isEmpty ? .high : .normal)
        return PressureLevel.worst(memory.pressure, cpu.pressure, alertLevel)
    }

    static let empty = SystemSnapshot(
        timestamp: Date(),
        memory: .empty,
        cpu: .empty,
        groupsByMemory: [],
        groupsByCPU: [],
        groupsByPressure: [],
        alerts: [],
        trackedProcessCount: 0,
        selfOverhead: .empty)
}

extension Fmt {
    static func bytes(_ value: UInt64) -> String {
        let gb = Double(value) / 1_073_741_824.0
        if gb >= 10 { return String(format: "%.1f GB", gb) }
        if gb >= 1 { return String(format: "%.2f GB", gb) }
        let mb = Double(value) / 1_048_576.0
        if mb >= 1 { return String(format: "%.0f MB", mb) }
        let kb = Double(value) / 1024.0
        return String(format: "%.0f KB", kb)
    }

    static func signedDeltaBytes(_ delta: Int64) -> String {
        let sign = delta >= 0 ? "+" : "-"
        let absVal = UInt64(delta == Int64.min ? Int64.max : abs(delta))
        return "\(sign)\(bytes(absVal))"
    }

    static func percent(_ value: Double) -> String {
        if value >= 100 { return String(format: "%.0f%%", value) }
        if value >= 10 { return String(format: "%.0f%%", value) }
        return String(format: "%.1f%%", value)
    }
}
