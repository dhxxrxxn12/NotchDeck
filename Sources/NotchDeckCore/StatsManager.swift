import Foundation
import Observation

/// Owns sampling state + history. Sampling runs ONLY while enabled by the
/// app layer (panel expanded AND Stats tab visible); the task is fully
/// cancelled otherwise, keeping idle cost at zero.
@MainActor
@Observable
public final class StatsManager {
    public private(set) var current: SystemStats?
    public private(set) var cpuHistory = RingBuffer<Double>(capacity: 60)
    public private(set) var memoryHistory = RingBuffer<Double>(capacity: 60)
    public private(set) var gpuHistory = RingBuffer<Double>(capacity: 60)
    public private(set) var networkDownHistory = RingBuffer<Double>(capacity: 60)
    public private(set) var networkUpHistory = RingBuffer<Double>(capacity: 60)

    // MARK: Settings (persisted)

    public var showCPU: Bool = true { didSet { persistBool(showCPU, Keys.showCPU) } }
    public var showMemory: Bool = true { didSet { persistBool(showMemory, Keys.showMemory) } }
    public var showGPU: Bool = true { didSet { persistBool(showGPU, Keys.showGPU) } }
    public var showNetwork: Bool = true { didSet { persistBool(showNetwork, Keys.showNetwork) } }
    public var showDisk: Bool = true { didSet { persistBool(showDisk, Keys.showDisk) } }
    public var sampleIntervalSeconds: Int = 1 {
        didSet {
            persistInt(sampleIntervalSeconds, Keys.sampleInterval)
            if samplingEnabled { restartLoop() }
        }
    }
    public var useBits: Bool = false { didSet { persistBool(useBits, Keys.useBits) } }
    public var networkFilterRaw: String = NetworkInterfaceFilter.all.rawValue {
        didSet { defaults.set(networkFilterRaw, forKey: Keys.networkFilter) }
    }

    public var networkFilter: NetworkInterfaceFilter {
        get { NetworkInterfaceFilter(rawValue: networkFilterRaw) ?? .all }
        set { networkFilterRaw = newValue.rawValue }
    }

    // MARK: Private

    private let sampler: any StatsSampler
    private let defaults: UserDefaults
    private var task: Task<Void, Never>?
    public private(set) var samplingEnabled = false

    private enum Keys {
        static let showCPU = "notchdeck.stats.showCPU"
        static let showMemory = "notchdeck.stats.showMemory"
        static let showGPU = "notchdeck.stats.showGPU"
        static let showNetwork = "notchdeck.stats.showNetwork"
        static let showDisk = "notchdeck.stats.showDisk"
        static let sampleInterval = "notchdeck.stats.sampleInterval"
        static let useBits = "notchdeck.stats.useBits"
        static let networkFilter = "notchdeck.stats.networkFilter"
    }

    public init(sampler: any StatsSampler, defaults: UserDefaults = .standard) {
        self.sampler = sampler
        self.defaults = defaults
        if defaults.object(forKey: Keys.showCPU) != nil { showCPU = defaults.bool(forKey: Keys.showCPU) }
        if defaults.object(forKey: Keys.showMemory) != nil { showMemory = defaults.bool(forKey: Keys.showMemory) }
        if defaults.object(forKey: Keys.showGPU) != nil { showGPU = defaults.bool(forKey: Keys.showGPU) }
        if defaults.object(forKey: Keys.showNetwork) != nil { showNetwork = defaults.bool(forKey: Keys.showNetwork) }
        if defaults.object(forKey: Keys.showDisk) != nil { showDisk = defaults.bool(forKey: Keys.showDisk) }
        if defaults.object(forKey: Keys.sampleInterval) != nil {
            sampleIntervalSeconds = max(1, defaults.integer(forKey: Keys.sampleInterval))
        }
        if defaults.object(forKey: Keys.useBits) != nil { useBits = defaults.bool(forKey: Keys.useBits) }
        if let f = defaults.string(forKey: Keys.networkFilter) { networkFilterRaw = f }
    }

    public func tearDown() {
        task?.cancel()
        task = nil
        samplingEnabled = false
    }

    // MARK: Sampling loop

    public func setSamplingEnabled(_ enabled: Bool) {
        guard enabled != samplingEnabled else { return }
        samplingEnabled = enabled
        if enabled {
            sampleNow()
            restartLoop()
        } else {
            task?.cancel()
            task = nil
        }
    }

    private func restartLoop() {
        task?.cancel()
        let interval = Double(sampleIntervalSeconds)
        task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                guard let self, !Task.isCancelled else { break }
                self.sampleNow()
            }
        }
    }

    /// One sample right now: updates `current` and pushes history (cap 60).
    /// Missing metrics (nil) simply don't push a history point.
    public func sampleNow() {
        let stats = sampler.sample(networkFilter: networkFilter)
        current = stats
        if let cpu = stats.cpuTotalPercent { cpuHistory.append(cpu) }
        if let mem = stats.memoryUsedPercent { memoryHistory.append(mem) }
        if let gpu = stats.gpuUtilizationPercent { gpuHistory.append(gpu) }
        if let down = stats.networkDownBytesPerSecond { networkDownHistory.append(down) }
        if let up = stats.networkUpBytesPerSecond { networkUpHistory.append(up) }
    }

    // MARK: Persistence helpers

    private func persistBool(_ value: Bool, _ key: String) { defaults.set(value, forKey: key) }
    private func persistInt(_ value: Int, _ key: String) { defaults.set(value, forKey: key) }
}
