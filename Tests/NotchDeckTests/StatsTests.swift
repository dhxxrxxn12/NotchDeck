import Foundation
import XCTest
@testable import NotchDeckCore

/// Fake sampler for StatsManager tests (the production sampler lives in the
/// app target and reads real host metrics).
@MainActor
private final class FakeSampler: StatsSampler {
    var next: SystemStats
    var callCount = 0
    init(_ stats: SystemStats) { next = stats }
    func sample(networkFilter: NetworkInterfaceFilter) -> SystemStats {
        callCount += 1
        return next
    }
}

@MainActor
final class StatsTests: XCTestCase {
    // MARK: CPU delta math (stride-4 ticks: user, sys, idle, nice)

    func testCpuPercentFromTickDeltas() {
        // One core: prev [100,0,100,0] -> curr [150,50,150,50]:
        // total delta 400, idle delta 100 -> 75% busy.
        let pct = StatsDelta.cpuPercent(prevTicks: [100, 0, 100, 0], currTicks: [150, 50, 150, 50])
        XCTAssertEqual(pct ?? -1, 75, accuracy: 0.001)
    }

    func testCpuPerCore() {
        // Core 0: 75% busy (as above). Core 1: only idle advanced -> 0%.
        let prev: [UInt32] = [100, 0, 100, 0, 0, 0, 50, 0]
        let curr: [UInt32] = [150, 50, 150, 50, 0, 0, 150, 0]
        let perCore = StatsDelta.cpuPerCorePercent(prevTicks: prev, currTicks: curr)
        XCTAssertEqual(perCore.count, 2)
        XCTAssertEqual(perCore[0], 75, accuracy: 0.001)
        XCTAssertEqual(perCore[1], 0, accuracy: 0.001)
        // Total averages cores.
        XCTAssertEqual(StatsDelta.cpuPercent(prevTicks: prev, currTicks: curr) ?? -1, 37.5, accuracy: 0.001)
    }

    func testCpuNoChangeIsZeroNotNil() {
        let ticks: [UInt32] = [10, 10, 10, 10]
        XCTAssertEqual(StatsDelta.cpuPercent(prevTicks: ticks, currTicks: ticks) ?? -1, 0, accuracy: 0.001)
    }

    // MARK: Network wraparound

    func testCounterDeltaWraparound32Bit() {
        // prev near 2^32, curr small after wrap: (2^32 - (2^32-10)) + 5 = 15
        let prev = UInt64(UInt32.max) - 9 // 4294967286
        XCTAssertEqual(StatsDelta.counterDelta(prev: prev, curr: 5, modulus: 1 << 32), 15)
        XCTAssertEqual(StatsDelta.counterDelta(prev: 100, curr: 250, modulus: 1 << 32), 150)
        XCTAssertEqual(StatsDelta.counterDelta(prev: 250, curr: 100, modulus: 0), 100) // reset heuristic
    }

    // MARK: Ring buffer

    func testRingBufferCapsAtCapacity() {
        var ring = RingBuffer<Int>(capacity: 3)
        for i in 1...5 { ring.append(i) }
        XCTAssertEqual(ring.values, [3, 4, 5])
        ring.append(6)
        XCTAssertEqual(ring.values, [4, 5, 6])
        ring.removeAll()
        XCTAssertTrue(ring.values.isEmpty)
    }

    // MARK: Formatting

    func testRateFormattingBitsAndBytes() {
        XCTAssertEqual(StatsFormat.rate(bytesPerSecond: nil, useBits: false), "n/a")
        XCTAssertEqual(StatsFormat.rate(bytesPerSecond: 500, useBits: false), "500 B/s")
        XCTAssertEqual(StatsFormat.rate(bytesPerSecond: 2048, useBits: false), "2 KB/s")
        XCTAssertEqual(StatsFormat.rate(bytesPerSecond: 2_500_000, useBits: false), "2.5 MB/s")
        XCTAssertEqual(StatsFormat.rate(bytesPerSecond: 250_000, useBits: true), "2.0 Mb/s")
        XCTAssertEqual(StatsFormat.rate(bytesPerSecond: 125, useBits: true), "1 Kb/s")
    }

    func testPercentFormattingNA() {
        XCTAssertEqual(StatsFormat.percent(nil), "n/a")
        XCTAssertEqual(StatsFormat.percent(42.4), "42%")
    }

    // MARK: Manager + fake sampler (incl. n/a fallback)

    func testManagerSamplesAndHistory() {
        var stats = SystemStats()
        stats.cpuTotalPercent = 25
        stats.memoryTotalBytes = 1000
        stats.memoryUsedBytes = 500
        stats.gpuUtilizationPercent = nil // unavailable -> n/a path
        let fake = FakeSampler(stats)
        let manager = StatsManager(sampler: fake, defaults: UserDefaults(suiteName: "StatsTests-\(UUID().uuidString)")!)

        manager.sampleNow()
        XCTAssertEqual(manager.current?.cpuTotalPercent, 25)
        XCTAssertEqual(manager.cpuHistory.values, [25])
        XCTAssertEqual(manager.memoryHistory.values, [50])
        XCTAssertTrue(manager.gpuHistory.values.isEmpty)
        XCTAssertNil(manager.current?.gpuUtilizationPercent)

        manager.sampleNow()
        XCTAssertEqual(manager.cpuHistory.values, [25, 25])
        XCTAssertEqual(fake.callCount, 2)
    }

    func testManagerHistoryCapsAt60() {
        var stats = SystemStats()
        stats.cpuTotalPercent = 10
        let fake = FakeSampler(stats)
        let manager = StatsManager(sampler: fake, defaults: UserDefaults(suiteName: "StatsTests-\(UUID().uuidString)")!)
        for _ in 0..<70 { manager.sampleNow() }
        XCTAssertEqual(manager.cpuHistory.values.count, 60)
    }
}
