import Foundation

// MARK: - Models

public enum MemoryPressureLevel: Sendable, Equatable {
    case normal
    case warn
    case critical
    case unknown
}

public enum NetworkInterfaceFilter: String, CaseIterable, Sendable {
    case all = "All Interfaces"
    case wifi = "Wi-Fi"
    case ethernet = "Ethernet"
}

/// One sampled snapshot. `nil` fields mean "could not be read on this
/// machine" — the UI shows `n/a` instead of crashing or faking numbers.
public struct SystemStats: Equatable, Sendable {
    public var cpuTotalPercent: Double?
    public var perCorePercent: [Double] = []
    public var memoryTotalBytes: UInt64 = 0
    public var memoryUsedBytes: UInt64 = 0
    public var memoryAppBytes: UInt64 = 0
    public var memoryWiredBytes: UInt64 = 0
    public var memoryCompressedBytes: UInt64 = 0
    public var memoryPressure: MemoryPressureLevel = .unknown
    public var gpuUtilizationPercent: Double?
    public var networkDownBytesPerSecond: Double?
    public var networkUpBytesPerSecond: Double?
    public var diskUsedBytes: UInt64?
    public var diskTotalBytes: UInt64?
    public var timestamp: Date = Date()

    public init() {}

    public var memoryUsedPercent: Double? {
        guard memoryTotalBytes > 0 else { return nil }
        return Double(memoryUsedBytes) / Double(memoryTotalBytes) * 100
    }
}

/// Sampling backend. The production sampler (app target) reads
/// host_processor_info / host_statistics64 / getifaddrs / IOKit /
/// URLResourceValues; tests inject a fake.
@MainActor
public protocol StatsSampler: AnyObject {
    func sample(networkFilter: NetworkInterfaceFilter) -> SystemStats
}

// MARK: - Delta math (pure, tested)

public enum StatsDelta {
    /// Utilization % from CPU tick arrays (stride 4 per core:
    /// [user, system, idle, nice]). Deltas only — never absolutes.
    /// Returns 0...100 across all cores (100 = every core busy).
    public static func cpuPercent(prevTicks: [UInt32], currTicks: [UInt32]) -> Double? {
        let perCore = cpuPerCorePercent(prevTicks: prevTicks, currTicks: currTicks)
        guard !perCore.isEmpty else { return nil }
        return perCore.reduce(0, +) / Double(perCore.count)
    }

    public static func cpuPerCorePercent(prevTicks: [UInt32], currTicks: [UInt32]) -> [Double] {
        let cores = min(prevTicks.count, currTicks.count) / 4
        guard cores > 0 else { return [] }
        var result: [Double] = []
        result.reserveCapacity(cores)
        for core in 0..<cores {
            let base = core * 4
            var total: UInt64 = 0
            var idle: UInt64 = 0
            for field in 0..<4 {
                let delta = UInt64(currTicks[base + field] &- prevTicks[base + field])
                total += delta
                if field == 2 { idle = delta } // idle is field index 2
            }
            result.append(total > 0 ? Double(total - idle) / Double(total) * 100 : 0)
        }
        return result
    }

    /// Counter delta with wraparound. `modulus` is 2^32 for 32-bit
    /// interface counters, 0 for "no wrap expected" (64-bit/reset
    /// counters: a decrease is treated as a reset to the new value).
    public static func counterDelta(prev: UInt64, curr: UInt64, modulus: UInt64) -> UInt64 {
        if curr >= prev { return curr - prev }
        if modulus > 0 { return (modulus - prev) + curr }
        return curr
    }
}

// MARK: - Ring buffer

/// Fixed-capacity rolling history (last 60 samples per metric).
public struct RingBuffer<Element> {
    public private(set) var values: [Element] = []
    public let capacity: Int

    public init(capacity: Int = 60) {
        self.capacity = max(1, capacity)
    }

    public mutating func append(_ value: Element) {
        values.append(value)
        if values.count > capacity {
            values.removeFirst(values.count - capacity)
        }
    }

    public mutating func removeAll() { values.removeAll() }
}

// MARK: - Formatting (pure, tested)

public enum StatsFormat {
    public static func percent(_ value: Double?) -> String {
        guard let value else { return "n/a" }
        return String(format: "%.0f%%", value)
    }

    public static func bytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .file)
    }

    public static func rate(bytesPerSecond: Double?, useBits: Bool) -> String {
        guard let v = bytesPerSecond, v.isFinite else { return "n/a" }
        if useBits {
            let bps = v * 8
            if bps >= 1_000_000 { return String(format: "%.1f Mb/s", bps / 1_000_000) }
            if bps >= 1_000 { return String(format: "%.0f Kb/s", bps / 1_000) }
            return String(format: "%.0f b/s", bps)
        }
        if v >= 1_000_000 { return String(format: "%.1f MB/s", v / 1_000_000) }
        if v >= 1_000 { return String(format: "%.0f KB/s", v / 1_000) }
        return String(format: "%.0f B/s", v)
    }
}
