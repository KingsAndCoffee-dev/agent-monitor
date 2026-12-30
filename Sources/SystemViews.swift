import AppKit
import SwiftUI

enum SystemSubTab: String, CaseIterable {
    case overview = "Overview"
    case memory = "Memory"
    case cpu = "CPU"
}

struct SystemTabView: View {
    @ObservedObject var resources: ResourceStore
    let onQuit: (AppGroup) -> Void
    let onRestart: (AppGroup) -> Void
    @AppStorage("systemSubTab") private var subTab = SystemSubTab.overview

    private var snap: SystemSnapshot { resources.snapshot }

    var body: some View {
        VStack(spacing: 6) {
            subTabBar
            switch subTab {
            case .overview:
                SystemSummaryCard(memory: snap.memory, cpu: snap.cpu, compact: false)
                if !snap.alerts.isEmpty {
                    AlertsCard(alerts: snap.alerts)
                }
                ProcessListCard(
                    title: "Top Pressure Apps",
                    groups: Array(snap.groupsByPressure.prefix(8)),
                    compact: false,
                    onQuit: onQuit,
                    onRestart: onRestart)
            case .memory:
                MemoryDetailCard(memory: snap.memory)
                ProcessListCard(
                    title: "Top Memory Footprint",
                    groups: Array(snap.groupsByMemory.prefix(12)),
                    compact: false,
                    onQuit: onQuit,
                    onRestart: onRestart)
            case .cpu:
                CPUDetailCard(cpu: snap.cpu)
                ProcessListCard(
                    title: "Top CPU Load",
                    groups: Array(snap.groupsByCPU.prefix(12)),
                    compact: false,
                    onQuit: onQuit,
                    onRestart: onRestart)
            }
            systemMetaRow
        }
    }

    private var subTabBar: some View {
        HStack(spacing: 4) {
            ForEach(SystemSubTab.allCases, id: \.self) { item in
                Button { subTab = item } label: {
                    HStack(spacing: 5) {
                        Circle().fill(subDotColor(item)).frame(width: 5, height: 5)
                        Text(item.rawValue)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                    }
                    .foregroundColor(subTab == item ? Theme.text : Theme.muted)
                    .frame(maxWidth: .infinity)
                    .frame(height: 22)
                    .background {
                        if subTab == item {
                            RoundedRectangle(cornerRadius: Theme.radiusSm)
                                .fill(Theme.highlight)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(subTab == item ? .isSelected : [])
            }
            Button { resources.refreshNow() } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Theme.muted)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Refresh system metrics now")
            .accessibilityLabel("Refresh system metrics")
        }
    }

    private func subDotColor(_ item: SystemSubTab) -> Color {
        switch item {
        case .overview: return Theme.color(snap.overallPressure)
        case .memory: return Theme.color(snap.memory.pressure)
        case .cpu: return Theme.color(snap.cpu.pressure)
        }
    }

    private var systemMetaRow: some View {
        HStack(spacing: 6) {
            if let notice = resources.statusNotice {
                Text(notice)
                    .foregroundColor(Theme.accent)
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else {
                Text("\(snap.trackedProcessCount) procs · Self \(Fmt.bytes(snap.selfOverhead.footprintBytes)) · \(Fmt.percent(snap.selfOverhead.cpuPercent))")
                    .foregroundColor(Theme.muted)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            Text(Fmt.time(snap.timestamp))
                .foregroundColor(Theme.muted)
                .fixedSize()
        }
        .font(.caption.monospacedDigit())
        .padding(.horizontal, 4)
    }
}

// MARK: - Cards

struct SystemSummaryCard: View {
    let memory: MemorySnapshot
    let cpu: CPUSnapshot
    let compact: Bool

    var body: some View {
        Card {
            HStack(spacing: 6) {
                Text("System")
                    .font(.callout.weight(.semibold))
                Spacer(minLength: 4)
                StatusTag(label: memory.pressure.rawValue, color: Theme.color(memory.pressure))
                if cpu.thermal != .nominal {
                    StatusTag(label: cpu.thermal.rawValue, color: Theme.color(cpu.thermal.pressure))
                }
            }

            MetricMeterRow(
                label: "RAM",
                value: "\(Fmt.bytes(memory.usedBytes)) / \(Fmt.bytes(memory.totalBytes))",
                fraction: memory.usedFraction,
                color: Theme.color(memory.pressure))

            HStack(spacing: 8) {
                Text("Compressed \(Fmt.bytes(memory.compressedBytes))")
                    .foregroundColor(Theme.muted)
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Text("Swap \(Fmt.bytes(memory.swapUsedBytes))")
                    .foregroundColor(memory.swapUsedBytes >= 1_073_741_824 ? Theme.warning : Theme.muted)
                    .font(.caption)
                    .lineLimit(1)
            }

            if !compact && memory.swapTotalBytes > 0 {
                MeterBar(fraction: memory.swapFraction, color: memory.swapUsedBytes >= 4 * 1_073_741_824 ? Theme.danger : Theme.warning)
            }

            MetricMeterRow(
                label: "CPU",
                value: "\(Fmt.percent(cpu.totalPercent)) · load \(String(format: "%.1f", cpu.load1))",
                fraction: cpu.totalPercent / 100.0,
                color: Theme.color(cpu.pressure))

            if !compact {
                HStack(spacing: 8) {
                    Text("Thermal: \(cpu.thermal.rawValue)")
                        .foregroundColor(cpu.thermal.isThrottled ? Theme.danger : Theme.muted)
                        .font(.caption)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(cpu.coreCount) cores · \(String(format: "%.1f %.1f %.1f", cpu.load1, cpu.load5, cpu.load15))")
                        .foregroundColor(Theme.muted)
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
    }
}

struct MemoryDetailCard: View {
    let memory: MemorySnapshot

    var body: some View {
        Card {
            HStack(spacing: 6) {
                Text("Memory & Swap")
                    .font(.callout.weight(.semibold))
                Spacer(minLength: 4)
                StatusTag(label: memory.pressure.rawValue, color: Theme.color(memory.pressure))
            }
            MetricMeterRow(
                label: "Physical Used",
                value: "\(Fmt.bytes(memory.usedBytes)) / \(Fmt.bytes(memory.totalBytes))",
                fraction: memory.usedFraction,
                color: Theme.color(memory.pressure))
            MetricRow("App Memory", Fmt.bytes(memory.appBytes))
            MetricRow("Wired Memory", Fmt.bytes(memory.wiredBytes))
            MetricRow("Compressed", Fmt.bytes(memory.compressedBytes),
                      color: memory.compressedBytes >= 4 * 1_073_741_824 ? Theme.warning : Theme.text)
            MetricRow("SSD Swap Used", "\(Fmt.bytes(memory.swapUsedBytes)) / \(Fmt.bytes(memory.swapTotalBytes))",
                      color: memory.swapUsedBytes >= 2 * 1_073_741_824 ? Theme.warning : Theme.text)
            if memory.swapTotalBytes > 0 {
                MeterBar(fraction: memory.swapFraction, color: memory.swapUsedBytes >= 4 * 1_073_741_824 ? Theme.danger : Theme.warning)
            }
        }
    }
}

struct CPUDetailCard: View {
    let cpu: CPUSnapshot

    var body: some View {
        Card {
            HStack(spacing: 6) {
                Text("CPU & Thermal")
                    .font(.callout.weight(.semibold))
                Spacer(minLength: 4)
                StatusTag(label: cpu.thermal.rawValue, color: Theme.color(cpu.thermal.pressure))
            }
            MetricMeterRow(
                label: "Total Load",
                value: Fmt.percent(cpu.totalPercent),
                fraction: cpu.totalPercent / 100.0,
                color: Theme.color(cpu.pressure))
            MetricRow("User / System", "\(Fmt.percent(cpu.userPercent)) / \(Fmt.percent(cpu.systemPercent))")
            MetricRow("Load Avg (1 / 5 / 15m)", String(format: "%.2f / %.2f / %.2f", cpu.load1, cpu.load5, cpu.load15))
            MetricRow("Logical Cores", "\(cpu.coreCount)")
            MetricRow("Throttling", cpu.thermal.isThrottled ? "Active (\(cpu.thermal.rawValue))" : "None",
                      color: cpu.thermal.isThrottled ? Theme.danger : Theme.success)
        }
    }
}

struct AlertsCard: View {
    let alerts: [HogAlert]

    var body: some View {
        Card {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(Theme.warning)
                Text("Detected Hogs & Leaks")
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
            }
            ForEach(alerts) { alert in
                HStack(alignment: .center, spacing: 6) {
                    StatusTag(label: alert.kind.rawValue, color: Theme.color(alert.kind))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(alert.appName)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text(alert.detail)
                            .font(.caption)
                            .foregroundColor(Theme.muted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

struct ProcessListCard: View {
    let title: String
    let groups: [AppGroup]
    let compact: Bool
    let onQuit: (AppGroup) -> Void
    let onRestart: (AppGroup) -> Void

    var body: some View {
        Card {
            HStack(spacing: 6) {
                Text(title)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("Footprint · CPU")
                    .font(.caption)
                    .foregroundColor(Theme.muted)
                    .lineLimit(1)
            }

            if groups.isEmpty {
                Text("Sampling processes…")
                    .foregroundColor(Theme.muted)
                    .font(.caption)
            } else {
                ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                    if index > 0 {
                        Rectangle().fill(Theme.hairline).frame(height: 1)
                    }
                    AppGroupRow(
                        group: group,
                        compact: compact,
                        onQuit: { onQuit(group) },
                        onRestart: { onRestart(group) })
                }
            }
        }
    }
}

struct AppGroupRow: View {
    let group: AppGroup
    let compact: Bool
    let onQuit: () -> Void
    let onRestart: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(group.displayName)
                    .font(.subheadline.weight(group.hasAlert ? .semibold : .medium))
                    .foregroundColor(group.hasAlert ? Theme.color(group.severity) : Theme.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(group.bundlePath ?? group.displayName)

                if group.processCount > 1 {
                    Text("×\(group.processCount)")
                        .font(.caption)
                        .foregroundColor(Theme.muted)
                        .fixedSize()
                }

                if let primary = group.alerts.first {
                    StatusTag(label: primary.rawValue, color: Theme.color(primary))
                        .fixedSize()
                }

                Spacer(minLength: 4)

                Text(Fmt.bytes(group.totalFootprintBytes))
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Theme.text)
                    .fixedSize()

                Text(Fmt.percent(group.totalCPUPercent))
                    .font(.caption)
                    .foregroundColor(group.totalCPUPercent >= 80 ? Theme.warning : Theme.muted)
                    .frame(minWidth: 38, alignment: .trailing)
                    .fixedSize()
            }

            if !compact {
                HStack(spacing: 6) {
                    if abs(group.footprintDeltaBytes) >= 16 * 1_048_576 {
                        Text(Fmt.signedDeltaBytes(group.footprintDeltaBytes))
                            .font(.caption)
                            .foregroundColor(group.footprintDeltaBytes > 0 ? Theme.warning : Theme.success)
                            .lineLimit(1)
                    } else if group.isBackground {
                        Text("Background")
                            .font(.caption)
                            .foregroundColor(Theme.muted)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if group.canRestart {
                        Button("Restart", action: onRestart)
                            .buttonStyle(ActionButtonStyle(tint: Theme.accent))
                            .help("Quit and relaunch \(group.displayName)")
                    }
                    if group.canQuit {
                        Button("Quit", action: onQuit)
                            .buttonStyle(ActionButtonStyle(tint: Theme.danger))
                            .help("Quit \(group.displayName)")
                    } else {
                        Text("System")
                            .font(.caption)
                            .foregroundColor(Theme.muted)
                            .help("Protected system process")
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Shared System UI Components (Zero Pills / Capsules)

struct StatusTag: View {
    let label: String
    let color: Color

    var body: some View {
        Text(label)
            .font(.caption.weight(.semibold))
            .foregroundColor(color)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: Theme.radiusSm).fill(color.opacity(0.18)))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusSm).stroke(color.opacity(0.35), lineWidth: 1))
    }
}

struct MeterBar: View {
    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { geo in
            let clamped = min(max(fraction, 0), 1)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: Theme.radiusSm)
                    .fill(Theme.highlight)
                RoundedRectangle(cornerRadius: Theme.radiusSm)
                    .fill(color)
                    .frame(width: max(geo.size.width * clamped, clamped > 0 ? 3 : 0))
            }
        }
        .frame(height: 6)
    }
}

struct MetricMeterRow: View {
    let label: String
    let value: String
    let fraction: Double
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            MetricRow(label, value)
            MeterBar(fraction: fraction, color: color)
        }
    }
}

struct MetricRow: View {
    let label: String
    let value: String
    let color: Color

    init(_ label: String, _ value: String, color: Color = Theme.text) {
        self.label = label
        self.value = value
        self.color = color
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .foregroundColor(Theme.muted)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 4)
            Text(value)
                .foregroundColor(color)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(value)
        }
        .accessibilityElement(children: .combine)
    }
}

struct ActionButtonStyle: ButtonStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.caption.weight(.medium))
            .foregroundColor(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: Theme.radiusSm)
                    .fill(tint.opacity(configuration.isPressed ? 0.28 : 0.14))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radiusSm)
                    .stroke(tint.opacity(0.30), lineWidth: 1)
            )
            .contentShape(Rectangle())
    }
}
