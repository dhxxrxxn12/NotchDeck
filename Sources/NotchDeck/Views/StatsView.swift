import NotchDeckCore
import SwiftUI

/// System Stats tab: glass metric cards with sparklines (CPU blue,
/// Memory green, GPU purple, Network orange, Disk teal). Tapping a card
/// opens its detail view.
struct StatsView: View {
    @Bindable var stats: StatsManager
    var liquidGlassEnabled: Bool = true

    // Manual State backing (no @State macro — CLT build note in README).
    private var _detail: State<Metric?>

    init(stats: StatsManager, liquidGlassEnabled: Bool = true) {
        self.stats = stats
        self.liquidGlassEnabled = liquidGlassEnabled
        _detail = State(initialValue: nil)
    }

    private enum Metric: CaseIterable {
        case cpu, memory, gpu, network, disk

        var title: String {
            switch self {
            case .cpu: return "CPU"
            case .memory: return "Memory"
            case .gpu: return "GPU"
            case .network: return "Network"
            case .disk: return "Disk"
            }
        }

        var symbol: String {
            switch self {
            case .cpu: return "cpu"
            case .memory: return "memorychip"
            case .gpu: return "gpu"
            case .network: return "network"
            case .disk: return "internaldrive"
            }
        }

        var color: Color {
            switch self {
            case .cpu: return .blue
            case .memory: return .green
            case .gpu: return .purple
            case .network: return .orange
            case .disk: return .teal
            }
        }
    }

    var body: some View {
        Group {
            if let detail = _detail.wrappedValue {
                detailView(for: detail)
            } else {
                gridView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Grid

    private var gridView: some View {
        // Single row of 5 compact cards — the expanded panel is only
        // ~96pt tall below the tab bar, so cards must be short and wide.
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 8) {
            if stats.showCPU { card(.cpu) }
            if stats.showMemory { card(.memory) }
            if stats.showGPU { card(.gpu) }
            if stats.showNetwork { card(.network) }
            if stats.showDisk { card(.disk) }
        }
    }

    private func card(_ metric: Metric) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { _detail.wrappedValue = metric }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: metric.symbol)
                        .foregroundStyle(metric.color)
                        .font(.system(size: 11))
                    Text(metric.title)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.65))
                    Spacer()
                    if metric == .memory {
                        pressureDot
                    }
                }
                Text(valueText(for: metric))
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                SparklineView(values: history(for: metric), color: metric.color)
                    .frame(height: 16)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .notchGlass(cornerRadius: 14, interactive: true, enabled: liquidGlassEnabled)
        }
        .buttonStyle(.plain)
    }

    private var pressureDot: some View {
        let level = stats.current?.memoryPressure ?? .unknown
        let color: Color = level == .normal ? .green : level == .warn ? .yellow : level == .critical ? .red : .gray
        return Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .help("Memory pressure: \(level == .normal ? "Normal" : level == .warn ? "Warn" : level == .critical ? "Critical" : "Unknown")")
    }

    // MARK: - Detail

    private func detailView(for metric: Metric) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { _detail.wrappedValue = nil }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                        Text(metric.title).font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                Spacer()
                Text(valueText(for: metric))
                    .font(.system(size: 20, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
            }

            SparklineView(values: history(for: metric), color: metric.color)
                .frame(height: 52)

            detailRows(for: metric)
        }
        }
    }

    @ViewBuilder
    private func detailRows(for metric: Metric) -> some View {
        let current = stats.current
        switch metric {
        case .cpu:
            if let perCore = current?.perCorePercent, !perCore.isEmpty {
                HStack(alignment: .bottom, spacing: 5) {
                    ForEach(Array(perCore.enumerated()), id: \.offset) { idx, value in
                        VStack(spacing: 3) {
                            ZStack(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.12))
                                RoundedRectangle(cornerRadius: 3).fill(Color.blue)
                                    .frame(height: max(3, CGFloat(value) / 100 * 54))
                            }
                            .frame(width: 14, height: 54)
                            Text("\(idx)").font(.system(size: 8, design: .monospaced))
                                .foregroundStyle(Color.white.opacity(0.5))
                        }
                        .help("Core \(idx): \(StatsFormat.percent(value))")
                    }
                    Spacer()
                }
            } else {
                Text("Per-core data unavailable").foregroundStyle(Color.white.opacity(0.55)).font(.system(size: 11))
            }
        case .memory:
            if let current {
                VStack(spacing: 4) {
                    memoryRow("Used", bytes: current.memoryUsedBytes, total: current.memoryTotalBytes, color: .green)
                    memoryRow("App (anonymous)", bytes: current.memoryAppBytes, total: current.memoryTotalBytes, color: .blue)
                    memoryRow("Wired", bytes: current.memoryWiredBytes, total: current.memoryTotalBytes, color: .orange)
                    memoryRow("Compressed", bytes: current.memoryCompressedBytes, total: current.memoryTotalBytes, color: .purple)
                }
            }
        case .gpu:
            Text(current?.gpuUtilizationPercent != nil
                 ? "Device utilization from IOKit (IOAccelerator)."
                 : "GPU utilization unavailable on this Mac (n/a).")
                .font(.system(size: 11))
                .foregroundStyle(Color.white.opacity(0.6))
        case .network:
            HStack(spacing: 18) {
                Label("Down \(StatsFormat.rate(bytesPerSecond: current?.networkDownBytesPerSecond, useBits: stats.useBits))", systemImage: "arrow.down.circle.fill")
                Label("Up \(StatsFormat.rate(bytesPerSecond: current?.networkUpBytesPerSecond, useBits: stats.useBits))", systemImage: "arrow.up.circle.fill")
            }
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(.white.opacity(0.85))
            Text("Interface filter: \(stats.networkFilter.rawValue)")
                .font(.system(size: 10.5))
                .foregroundStyle(Color.white.opacity(0.5))
        case .disk:
            if let current, let used = current.diskUsedBytes, let total = current.diskTotalBytes, total > 0 {
                VStack(alignment: .leading, spacing: 5) {
                    ProgressView(value: Double(used), total: Double(total))
                        .tint(.teal)
                    Text("\(StatsFormat.bytes(used)) of \(StatsFormat.bytes(total)) used on the boot volume")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.65))
                }
            } else {
                Text("Disk capacity unavailable (n/a)").font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.6))
            }
        }
    }

    private func memoryRow(_ label: String, bytes: UInt64, total: UInt64, color: Color) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.7)).frame(width: 118, alignment: .leading)
            ProgressView(value: total > 0 ? Double(bytes) / Double(total) : 0)
                .tint(color)
                .frame(maxWidth: 120)
            Text(StatsFormat.bytes(bytes))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.white.opacity(0.85))
            Spacer()
        }
    }

    // MARK: - Values

    private func valueText(for metric: Metric) -> String {
        guard let s = stats.current else { return "n/a" }
        switch metric {
        case .cpu:
            return StatsFormat.percent(s.cpuTotalPercent)
        case .memory:
            guard s.memoryTotalBytes > 0 else { return "n/a" }
            return "\(StatsFormat.bytes(s.memoryUsedBytes)) / \(StatsFormat.bytes(s.memoryTotalBytes))"
        case .gpu:
            return StatsFormat.percent(s.gpuUtilizationPercent)
        case .network:
            return "↓ \(StatsFormat.rate(bytesPerSecond: s.networkDownBytesPerSecond, useBits: stats.useBits))"
        case .disk:
            guard let used = s.diskUsedBytes, let total = s.diskTotalBytes, total > 0 else { return "n/a" }
            let gb = 1_000_000_000.0
            if Double(total) / gb >= 100 {
                return "\(Int((Double(used) / gb).rounded()))/\(Int((Double(total) / gb).rounded())) GB"
            }
            return "\(StatsFormat.bytes(used)) / \(StatsFormat.bytes(total))"
        }
    }

    private func history(for metric: Metric) -> [Double] {
        switch metric {
        case .cpu: return stats.cpuHistory.values
        case .memory: return stats.memoryHistory.values
        case .gpu: return stats.gpuHistory.values
        case .network: return stats.networkDownHistory.values
        case .disk: return []
        }
    }
}

// MARK: - Sparkline

struct SparklineView: View {
    var values: [Double]
    var color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if values.count >= 2 {
                    Path { path in
                        let maxV = max(values.max() ?? 1, 1)
                        let minV = min(values.min() ?? 0, 0)
                        let range = max(maxV - minV, 0.001)
                        let stepX = geo.size.width / CGFloat(values.count - 1)
                        for i in values.indices {
                            let x = CGFloat(i) * stepX
                            let y = geo.size.height - CGFloat((values[i] - minV) / range) * (geo.size.height - 4) - 2
                            if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                        }
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))

                    Path { path in
                        let maxV = max(values.max() ?? 1, 1)
                        let minV = min(values.min() ?? 0, 0)
                        let range = max(maxV - minV, 0.001)
                        let stepX = geo.size.width / CGFloat(values.count - 1)
                        path.move(to: CGPoint(x: 0, y: geo.size.height))
                        for i in values.indices {
                            let x = CGFloat(i) * stepX
                            let y = geo.size.height - CGFloat((values[i] - minV) / range) * (geo.size.height - 4) - 2
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                        path.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height))
                        path.closeSubpath()
                    }
                    .fill(color.opacity(0.18))
                } else {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: geo.size.height / 2))
                        path.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height / 2))
                    }
                    .stroke(color.opacity(0.35), style: StrokeStyle(lineWidth: 1.2, dash: [3, 4]))
                }
            }
        }
        .animation(.linear(duration: 0.4), value: values)
    }
}
