import SwiftUI
import AppKit

@MainActor
public final class HUDLayoutMetrics {
    public var collapsedSize: CGSize = CGSize(width: 72, height: 150)
    public var expandedSize: CGSize = CGSize(width: 322, height: 440)
    public var onExpandedSizeChanged: ((CGSize) -> Void)?

    public init() {}

    public func updateCollapsedSize(_ newSize: CGSize) {
        guard newSize.width > 10, newSize.height > 10 else { return }
        if abs(collapsedSize.width - newSize.width) > 0.5 || abs(collapsedSize.height - newSize.height) > 0.5 {
            collapsedSize = newSize
        }
    }

    public func updateExpandedSize(_ newSize: CGSize) {
        guard newSize.width > 40, newSize.height > 20 else { return }
        if abs(expandedSize.width - newSize.width) > 0.5 || abs(expandedSize.height - newSize.height) > 0.5 {
            expandedSize = newSize
            onExpandedSizeChanged?(newSize)
        }
    }
}

private struct ViewSizeObserver: View {
    let onChange: (CGSize) -> Void

    var body: some View {
        GeometryReader { geo in
            Color.clear
                .onAppear {
                    let s = geo.size
                    DispatchQueue.main.async { onChange(s) }
                }
                .onChange(of: geo.size) { newSize in
                    DispatchQueue.main.async { onChange(newSize) }
                }
        }
    }
}

public struct HUDRootView: View {
    @ObservedObject var coordinator: TelemetryCoordinator
    @ObservedObject var settings: HUDSettings
    private let layoutMetrics: HUDLayoutMetrics

    public init(
        coordinator: TelemetryCoordinator,
        settings: HUDSettings,
        layoutMetrics: HUDLayoutMetrics
    ) {
        self.coordinator = coordinator
        self.settings = settings
        self.layoutMetrics = layoutMetrics
    }

    public var body: some View {
        let collapsed = settings.isCollapsedOnRightEdge
        let isCompact = settings.displayMode == .compact

        ZStack(alignment: .topTrailing) {
            // Expanded View (Dashboard or Compact Pill)
            Group {
                switch settings.displayMode {
                case .dashboard:
                    dashboardCard
                case .compact:
                    compactPill
                }
            }
            .background(
                ViewSizeObserver { size in
                    layoutMetrics.updateExpandedSize(size)
                }
            )
            .scaleEffect(
                x: collapsed ? (isCompact ? 0.55 : 0.86) : 1.0,
                y: collapsed ? (isCompact ? 1.0 : 0.86) : 1.0,
                anchor: .topTrailing
            )
            .offset(x: collapsed ? 24 : 0)
            .opacity(collapsed ? 0.0 : 1.0)
            .allowsHitTesting(!collapsed)

            // Collapsed Right-Edge View (strict geometric subset of expanded view!)
            if settings.isDockedToRightEdge {
                Group {
                    switch settings.displayMode {
                    case .dashboard:
                        rightEdgeDashboardTab
                    case .compact:
                        rightEdgeCompactTab
                    }
                }
                .background(
                    ViewSizeObserver { size in
                        layoutMetrics.updateCollapsedSize(size)
                    }
                )
                .scaleEffect(
                    x: collapsed ? 1.0 : (isCompact ? 1.05 : 0.92),
                    y: collapsed ? 1.0 : (isCompact ? 1.0 : 0.92),
                    anchor: .topTrailing
                )
                .opacity(collapsed ? 1.0 : 0.0)
                .allowsHitTesting(collapsed)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .animation(.spring(response: 0.22, dampingFraction: 0.86), value: collapsed)
        .environment(\.colorScheme, .dark)
    }

    // MARK: - Collapsed State for Compact Mode (Horizontal Mini Pill — same height as Compact Pill!)

    private var rightEdgeCompactTab: some View {
        let snap = coordinator.snapshot
        let cpuColor = Formatters.metricColor(percent: snap.cpuTotalUsage)
        let gpuColor = Formatters.metricColor(percent: snap.gpuUsage)

        return HStack(spacing: 7) {
            Image(systemName: "chevron.compact.left")
                .font(.system(size: 11, weight: .heavy))
                .foregroundColor(.white.opacity(0.70))

            Circle()
                .fill(cpuColor)
                .frame(width: 6.5, height: 6.5)
                .shadow(color: cpuColor.opacity(0.85), radius: 4)

            HStack(spacing: 3) {
                Text("C")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.55))
                Text(String(format: "%2.0f%%", snap.cpuTotalUsage))
                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                    .foregroundColor(cpuColor)
            }

            dividerLine

            HStack(spacing: 3) {
                Text("G")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.55))
                Text(String(format: "%2.0f%%", snap.gpuUsage))
                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                    .foregroundColor(gpuColor)
            }
        }
        .monospacedDigit()
        .shadow(color: .black.opacity(0.9), radius: 2, x: 0, y: 1)
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(hudBackground(cornerRadius: 18))
        .padding(6)
    }

    // MARK: - Collapsed State for Dashboard Mode (Vertical Mini Strip — subset of Dashboard Card!)

    private var rightEdgeDashboardTab: some View {
        let snap = coordinator.snapshot
        let cpuColor = Formatters.metricColor(percent: snap.cpuTotalUsage)
        let gpuColor = Formatters.metricColor(percent: snap.gpuUsage)
        let memColor = Formatters.metricColor(percent: snap.memoryUsagePercent)

        return HStack(spacing: 6) {
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [cpuColor, gpuColor, memColor],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 3.5, height: 108)
                .shadow(color: cpuColor.opacity(0.85), radius: 4)

            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.compact.left")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundColor(.white.opacity(0.75))
                    Circle()
                        .fill(cpuColor)
                        .frame(width: 6, height: 6)
                }

                collapsedMetricItem(label: "CPU", value: snap.cpuTotalUsage, color: cpuColor)
                collapsedMetricItem(label: "GPU", value: snap.gpuUsage, color: gpuColor)
                collapsedMetricItem(label: "RAM", value: snap.memoryUsagePercent, color: memColor)

                if let temp = snap.cpuTempCelsius {
                    Text(String(format: "%.0f°C", temp))
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundColor(Formatters.tempColor(celsius: temp))
                }
            }
        }
        .monospacedDigit()
        .shadow(color: .black.opacity(0.9), radius: 2, x: 0, y: 1)
        .padding(.leading, 9)
        .padding(.trailing, 8)
        .padding(.vertical, 11)
        .background(hudBackground(cornerRadius: 14))
        .padding(6)
    }

    private func collapsedMetricItem(label: String, value: Double, color: Color) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            HStack(spacing: 3) {
                Text(label)
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.55))
                Text(String(format: "%2.0f%%", value))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(color)
            }
            ZStack(alignment: .trailing) {
                Capsule()
                    .fill(Color.white.opacity(0.12))
                    .frame(width: 42, height: 3)
                Capsule()
                    .fill(color)
                    .frame(width: max(3, 42 * CGFloat(min(100, max(0, value)) / 100.0)), height: 3)
            }
        }
    }

    // MARK: - Compact Pill Mode

    private var compactPill: some View {
        let snap = coordinator.snapshot
        return HStack(spacing: 12) {
            Circle()
                .fill(settings.effectiveClickThrough ? Color(red: 0.24, green: 0.92, blue: 0.75) : Color.orange)
                .frame(width: 7, height: 7)
                .shadow(color: (settings.effectiveClickThrough ? Color.mint : Color.orange).opacity(0.8), radius: 4)

            HStack(spacing: 4) {
                Text("CPU")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.65))
                Text(String(format: "%4.1f%%", snap.cpuTotalUsage))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundColor(Formatters.metricColor(percent: snap.cpuTotalUsage))
                if let temp = snap.cpuTempCelsius {
                    Text(String(format: "%.0f°", temp))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(Formatters.tempColor(celsius: temp))
                }
            }

            dividerLine

            HStack(spacing: 4) {
                Text("GPU")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.65))
                Text(String(format: "%4.1f%%", snap.gpuUsage))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundColor(Formatters.metricColor(percent: snap.gpuUsage))
            }

            dividerLine

            HStack(spacing: 4) {
                Text("RAM")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.65))
                Text(String(format: "%.1fG", snap.memoryUsedGB))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundColor(Formatters.metricColor(percent: snap.memoryUsagePercent))
            }

            dividerLine

            HStack(spacing: 6) {
                Text("↓" + Formatters.formatBytesRate(snap.netDownloadBytesPerSec))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(Color(red: 0.38, green: 0.85, blue: 1.0))
                Text("↑" + Formatters.formatBytesRate(snap.netUploadBytesPerSec))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(Color(red: 0.65, green: 0.55, blue: 1.0))
            }

            if let watts = snap.systemPowerWatts {
                dividerLine
                Text(String(format: "⚡%.1fW", watts))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(Color(red: 1.0, green: 0.84, blue: 0.32))
            }
        }
        .fixedSize(horizontal: true, vertical: true)
        .monospacedDigit()
        .shadow(color: .black.opacity(0.9), radius: 2, x: 0, y: 1)
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background(hudBackground(cornerRadius: 18))
        .padding(6)
    }

    // MARK: - Full Dashboard Mode

    private var dashboardCard: some View {
        let snap = coordinator.snapshot
        return VStack(alignment: .leading, spacing: 10) {
            headerSection(snap: snap)

            sectionDivider

            cpuSection(snap: snap)

            sectionDivider

            gpuSection(snap: snap)

            sectionDivider

            memorySection(snap: snap)

            if settings.showThermalAndPower {
                sectionDivider
                thermalFanSection(snap: snap)
            }

            if settings.showNetworkAndDisk {
                sectionDivider
                networkDiskSection(snap: snap)
            }

            if settings.showTopProcesses {
                sectionDivider
                topProcessesSection(snap: snap)
            }
        }
        .monospacedDigit()
        .shadow(color: .black.opacity(0.88), radius: 2, x: 0, y: 1)
        .padding(14)
        .frame(width: 310)
        .background(hudBackground(cornerRadius: 16))
        .padding(6)
    }

    // MARK: - Sections

    private func headerSection(snap: SystemSnapshot) -> some View {
        let t = settings.l10n
        return HStack(spacing: 6) {
            Circle()
                .fill(settings.effectiveClickThrough ? Color(red: 0.24, green: 0.92, blue: 0.75) : Color.orange)
                .frame(width: 7, height: 7)
                .shadow(color: (settings.effectiveClickThrough ? Color.mint : Color.orange).opacity(0.8), radius: 4)

            Text("MACPULSE")
                .font(.system(size: 11, weight: .heavy, design: .monospaced))
                .tracking(1.2)
                .foregroundColor(.white.opacity(0.92))

            if let watts = snap.systemPowerWatts {
                Text(String(format: "⚡ %.1fW", watts))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(Color(red: 1.0, green: 0.84, blue: 0.32))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.08))
                    )
            }

            Spacer()

            if settings.effectiveClickThrough {
                Text(t.lockClickThroughBadge)
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.50))
            } else {
                Text(t.unlockedDraggableBadge)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundColor(Color.orange)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.orange.opacity(0.18)))
            }
        }
    }

    private func cpuSection(snap: SystemSnapshot) -> some View {
        let t = settings.l10n
        let color = Formatters.metricColor(percent: snap.cpuTotalUsage)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Label {
                    Text("CPU")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                } icon: {
                    Image(systemName: "cpu")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(color)
                }

                Text("\(snap.pCoreCount)P+\(snap.eCoreCount)E")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.52))

                Spacer()

                if let temp = snap.cpuTempCelsius {
                    Text(String(format: "%.1f°C", temp))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(Formatters.tempColor(celsius: temp))
                        .padding(.trailing, 4)
                }

                Text(String(format: "%5.1f%%", snap.cpuTotalUsage))
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundColor(color)
            }

            SparklineView(values: snap.cpuHistory, accentColor: color, height: 32)

            HStack(spacing: 10) {
                miniClusterBar(
                    label: t.pCoreShort,
                    percent: snap.pCoreUsage,
                    color: Formatters.metricColor(percent: snap.pCoreUsage)
                )
                miniClusterBar(
                    label: t.eCoreShort,
                    percent: snap.eCoreUsage,
                    color: Color(red: 0.35, green: 0.78, blue: 1.0)
                )
            }

            if settings.showPerCoreBars, !snap.perCoreUsages.isEmpty {
                PerCoreMiniBarsView(usages: snap.perCoreUsages, eCoreCount: snap.eCoreCount)
                    .padding(.top, 2)
            }
        }
    }

    private func gpuSection(snap: SystemSnapshot) -> some View {
        let t = settings.l10n
        let color = Formatters.metricColor(percent: snap.gpuUsage)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Label {
                    Text("GPU")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                } icon: {
                    Image(systemName: "sparkles.tv")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(color)
                }

                Text(String(format: "%@ %.0fM", t.vramPrefix, snap.gpuMemoryMB))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.55))

                Spacer()

                if let temp = snap.gpuTempCelsius {
                    Text(String(format: "%.1f°C", temp))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(Formatters.tempColor(celsius: temp))
                        .padding(.trailing, 4)
                }

                Text(String(format: "%5.1f%%", snap.gpuUsage))
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundColor(color)
            }

            SparklineView(values: snap.gpuHistory, accentColor: color, height: 30)

            HStack(spacing: 10) {
                miniClusterBar(
                    label: t.renderShort,
                    percent: snap.gpuRenderUsage,
                    color: Color(red: 0.72, green: 0.52, blue: 1.0)
                )
                miniClusterBar(
                    label: t.tilerShort,
                    percent: snap.gpuTilerUsage,
                    color: Color(red: 0.38, green: 0.85, blue: 1.0)
                )
            }
        }
    }

    private func memorySection(snap: SystemSnapshot) -> some View {
        let t = settings.l10n
        let color = Formatters.metricColor(percent: snap.memoryUsagePercent)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Label {
                    Text(t.memoryTitle)
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                } icon: {
                    Image(systemName: "memorychip")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(color)
                }

                Text("\(t.pressurePrefix)\(t.pressureText(snap.memoryPressure))")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(pressureColor(snap.memoryPressure))

                Spacer()

                Text(String(format: "%.1f / %.0f GB", snap.memoryUsedGB, snap.memoryTotalGB))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.82))

                Text(String(format: "%4.0f%%", snap.memoryUsagePercent))
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundColor(color)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.white.opacity(0.10))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(
                            LinearGradient(
                                colors: [color.opacity(0.75), color],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(4, geo.size.width * CGFloat(min(100, max(0, snap.memoryUsagePercent)) / 100.0)))
                }
            }
            .frame(height: 6)

            HStack {
                Text(String(format: "%@%.1fG", t.wiredPrefix, snap.memoryWiredGB))
                Spacer()
                Text(String(format: "%@%.1fG", t.compressedPrefix, snap.memoryCompressedGB))
                Spacer()
                Text(String(format: "Swap:%.0fM", snap.swapUsedMB))
                    .foregroundColor(snap.swapUsedMB > 512 ? Color.orange : .white.opacity(0.60))
            }
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundColor(.white.opacity(0.60))
        }
    }

    private func thermalFanSection(snap: SystemSnapshot) -> some View {
        let t = settings.l10n
        return HStack(spacing: 8) {
            Image(systemName: "fanblades")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(Color(red: 0.38, green: 0.85, blue: 1.0))

            if snap.fans.isEmpty {
                Text(t.fanPassive)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.72))
            } else {
                let allZero = snap.fans.allSatisfy { $0.currentRPM == 0 }
                if allZero {
                    Text(String(format: t.fanSilentZeroFormat, snap.fans.count))
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundColor(Color(red: 0.24, green: 0.92, blue: 0.75))
                } else {
                    let rpmText = snap.fans.map { "#\($0.id + 1):\($0.currentRPM)" }.joined(separator: " ")
                    Text("\(t.fanActivePrefix) \(rpmText) RPM")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(Color(red: 0.38, green: 0.85, blue: 1.0))
                }
            }

            Spacer()

            if let nand = snap.nandTempCelsius {
                Text(String(format: "SSD %.0f°C", nand))
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.68))
            }
        }
    }

    private func networkDiskSection(snap: SystemSnapshot) -> some View {
        let t = settings.l10n
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: "network")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(Color(red: 0.38, green: 0.85, blue: 1.0))
                Text(t.networkTitle)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.85))
                Spacer()
                Text("↓ " + Formatters.formatBytesRate(snap.netDownloadBytesPerSec))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(Color(red: 0.38, green: 0.85, blue: 1.0))
                Text("↑ " + Formatters.formatBytesRate(snap.netUploadBytesPerSec))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(Color(red: 0.72, green: 0.56, blue: 1.0))
            }

            HStack {
                Image(systemName: "internaldrive")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(Color(red: 0.24, green: 0.92, blue: 0.75))
                Text(String(format: t.diskFreeFormat, snap.diskFreeGB))
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.75))
                Spacer()
                Text("R " + Formatters.formatBytesRate(snap.diskReadBytesPerSec))
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.78))
                Text("W " + Formatters.formatBytesRate(snap.diskWriteBytesPerSec))
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.78))
            }
        }
    }

    private func topProcessesSection(snap: SystemSnapshot) -> some View {
        let t = settings.l10n
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(t.topProcessesTitle)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.52))
                Spacer()
                Text("CPU%")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.52))
            }

            if snap.topProcesses.isEmpty {
                Text(t.samplingPlaceholder)
                    .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                    .foregroundColor(.white.opacity(0.45))
            } else {
                ForEach(snap.topProcesses) { proc in
                    HStack {
                        Text(proc.name)
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundColor(.white.opacity(0.86))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer()
                        Text(String(format: "%5.1f%%", proc.cpuPercent))
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundColor(Formatters.metricColor(percent: min(100, proc.cpuPercent)))
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func miniClusterBar(label: String, percent: Double, color: Color) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundColor(.white.opacity(0.68))
                .frame(width: 38, alignment: .leading)
                .lineLimit(1)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2.5)
                        .fill(Color.white.opacity(0.10))
                    RoundedRectangle(cornerRadius: 2.5)
                        .fill(color)
                        .frame(width: max(2, geo.size.width * CGFloat(min(100, max(0, percent)) / 100.0)))
                }
            }
            .frame(height: 5)

            Text(String(format: "%3.0f%%", percent))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundColor(.white.opacity(0.82))
                .frame(width: 30, alignment: .trailing)
        }
    }

    private func pressureColor(_ state: MemoryPressureState) -> Color {
        switch state {
        case .normal: return Color(red: 0.24, green: 0.92, blue: 0.75)
        case .warning: return Color(red: 1.0, green: 0.76, blue: 0.22)
        case .critical: return Color(red: 1.0, green: 0.35, blue: 0.38)
        }
    }

    private var sectionDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.10))
            .frame(height: 0.5)
    }

    private var dividerLine: some View {
        Rectangle()
            .fill(Color.white.opacity(0.18))
            .frame(width: 1, height: 12)
    }

    private func hudBackground(cornerRadius: CGFloat) -> some View {
        let alpha = settings.backgroundOpacity
        return ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.08, green: 0.11, blue: 0.17).opacity(min(0.95, alpha * 1.12)),
                            Color(red: 0.04, green: 0.06, blue: 0.10).opacity(min(0.96, alpha * 1.20))
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            settings.effectiveClickThrough
                                ? Color.white.opacity(max(0.14, alpha * 0.48))
                                : Color.orange.opacity(0.90),
                            settings.effectiveClickThrough
                                ? Color.white.opacity(max(0.05, alpha * 0.18))
                                : Color.orange.opacity(0.45)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: settings.effectiveClickThrough ? 0.9 : 1.6
                )
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}
