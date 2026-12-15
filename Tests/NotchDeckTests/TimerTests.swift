import Foundation
import XCTest
@testable import NotchDeckCore

/// Deterministic clock: tests advance time explicitly, including
/// sleep-sized jumps (advance >> duration in one step).
private final class FakeClock: TimerClock {
    var now: Date
    init(_ start: Date = Date(timeIntervalSinceReferenceDate: 1_000_000)) { now = start }
    func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

@MainActor
final class TimerTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "NotchDeckTests-\(UUID().uuidString)")!
    }

    private func makeManager(clock: FakeClock, defaults: UserDefaults) -> TimerManager {
        TimerManager(clock: clock, defaults: defaults)
    }

    // MARK: Steppers / clamping

    func testClamping() {
        let tm = makeManager(clock: FakeClock(), defaults: makeDefaults())
        tm.hours = 150
        tm.minutes = 99
        tm.seconds = -5
        XCTAssertEqual(tm.hours, 99)
        XCTAssertEqual(tm.minutes, 59)
        XCTAssertEqual(tm.seconds, 0)
    }

    func testStartDisabledAtZero() {
        let tm = makeManager(clock: FakeClock(), defaults: makeDefaults())
        tm.setDuration(seconds: 0)
        XCTAssertFalse(tm.canStart)
        tm.setDuration(seconds: 1)
        XCTAssertTrue(tm.canStart)
    }

    func testSetDurationSplits() {
        let tm = makeManager(clock: FakeClock(), defaults: makeDefaults())
        tm.setDuration(seconds: 3661)
        XCTAssertEqual(tm.hours, 1)
        XCTAssertEqual(tm.minutes, 1)
        XCTAssertEqual(tm.seconds, 1)
        XCTAssertEqual(tm.durationSeconds, 3661)
    }

    // MARK: Countdown (clock-injected, not tick-counted)

    func testCountdownUsesDeadlineNotTicks() {
        let clock = FakeClock()
        let tm = makeManager(clock: clock, defaults: makeDefaults())
        tm.setDuration(seconds: 60)
        tm.start()
        XCTAssertEqual(tm.state, .running)
        XCTAssertEqual(tm.remaining, 60, accuracy: 0.001)

        clock.advance(10)
        tm.refresh() // a single refresh after a 10s jump: remaining drops by 10, not by 1 tick
        XCTAssertEqual(tm.remaining, 50, accuracy: 0.001)
        XCTAssertEqual(tm.state, .running)
    }

    func testPauseFreezesAndResumeContinues() {
        let clock = FakeClock()
        let tm = makeManager(clock: clock, defaults: makeDefaults())
        tm.setDuration(seconds: 300)
        tm.start()
        clock.advance(100)
        tm.pause()
        XCTAssertEqual(tm.state, .paused)
        XCTAssertEqual(tm.remaining, 200, accuracy: 0.001)

        clock.advance(600) // time passes while paused: no effect
        tm.refresh()
        XCTAssertEqual(tm.remaining, 200, accuracy: 0.001)

        tm.start() // resume
        XCTAssertEqual(tm.state, .running)
        clock.advance(50)
        XCTAssertEqual(tm.remaining, 150, accuracy: 0.001)
    }

    func testFinishFiresOnceAtDeadline() {
        let clock = FakeClock()
        let tm = makeManager(clock: clock, defaults: makeDefaults())
        var finishes = 0
        tm.onFinish = { finishes += 1 }
        tm.setDuration(seconds: 30)
        tm.start()
        clock.advance(29)
        tm.refresh()
        XCTAssertEqual(tm.state, .running)
        clock.advance(2) // past deadline (sleep-style jump)
        tm.refresh()
        XCTAssertEqual(tm.state, .finished)
        XCTAssertEqual(tm.remaining, 0, accuracy: 0.001)
        tm.refresh()
        XCTAssertEqual(finishes, 1)
    }

    func testSleepJumpFinishesTimer() {
        // Sleep/wake behavior: the deadline is absolute, so waking up
        // long after the end time finishes immediately on next refresh.
        let clock = FakeClock()
        let tm = makeManager(clock: clock, defaults: makeDefaults())
        tm.setDuration(seconds: 60)
        tm.start()
        clock.advance(3600) // "slept" for an hour
        tm.refresh()
        XCTAssertEqual(tm.state, .finished)
    }

    func testProgressFraction() {
        let clock = FakeClock()
        let tm = makeManager(clock: clock, defaults: makeDefaults())
        tm.setDuration(seconds: 200)
        tm.start()
        clock.advance(50)
        XCTAssertEqual(tm.progress, 0.75, accuracy: 0.001)
    }

    // MARK: Persistence across restarts

    func testRunningTimerRestoresAcrossInstances() {
        let defaults = makeDefaults()
        let clock = FakeClock()
        let first = makeManager(clock: clock, defaults: defaults)
        first.setDuration(seconds: 300)
        first.start()
        clock.advance(120)

        let second = makeManager(clock: clock, defaults: defaults)
        XCTAssertEqual(second.state, .running)
        XCTAssertEqual(second.remaining, 180, accuracy: 1.0)
        second.tearDown()
    }

    func testExpiredTimerRestoresAsFinishedWithoutFiring() {
        let defaults = makeDefaults()
        let clock = FakeClock()
        let first = makeManager(clock: clock, defaults: defaults)
        first.setDuration(seconds: 60)
        first.start()

        clock.advance(3600) // app was quit; timer ended meanwhile
        let second = makeManager(clock: clock, defaults: defaults)
        var finishes = 0
        second.onFinish = { finishes += 1 }
        XCTAssertEqual(second.state, .finished)
        second.refresh()
        XCTAssertEqual(finishes, 0) // no chime at launch for a restore-expired timer
    }

    func testPausedTimerRestores() {
        let defaults = makeDefaults()
        let clock = FakeClock()
        let first = makeManager(clock: clock, defaults: defaults)
        first.setDuration(seconds: 300)
        first.start()
        clock.advance(75)
        first.pause()

        let second = makeManager(clock: clock, defaults: defaults)
        XCTAssertEqual(second.state, .paused)
        XCTAssertEqual(second.remaining, 225, accuracy: 1.0)
    }

    // MARK: Presets

    func testDefaultPresetsSeeded() {
        let tm = makeManager(clock: FakeClock(), defaults: makeDefaults())
        XCTAssertEqual(tm.presets.map(\.name), ["Focus", "Break", "Deep Work"])
        XCTAssertEqual(tm.presets.map(\.durationSeconds), [1500, 300, 3000])
    }

    func testPresetCrudAndPersistence() {
        let defaults = makeDefaults()
        let clock = FakeClock()
        let tm = makeManager(clock: clock, defaults: defaults)
        let custom = tm.addPreset(name: "Sprint", durationSeconds: 900, colorHex: "#FF453A")
        tm.updatePreset(id: custom.id, name: "Sprint+", durationSeconds: 600, colorHex: "#0A84FF")
        XCTAssertEqual(tm.presets.last?.name, "Sprint+")
        XCTAssertEqual(tm.presets.last?.durationSeconds, 600)

        let reloaded = makeManager(clock: clock, defaults: defaults)
        XCTAssertEqual(reloaded.presets.last?.name, "Sprint+")

        reloaded.deletePreset(id: custom.id)
        XCTAssertFalse(reloaded.presets.contains { $0.id == custom.id })

        let reloaded2 = makeManager(clock: clock, defaults: defaults)
        XCTAssertFalse(reloaded2.presets.contains { $0.id == custom.id })
    }

    func testPresetReorderPersists() {
        let defaults = makeDefaults()
        let clock = FakeClock()
        let tm = makeManager(clock: clock, defaults: defaults)
        tm.movePreset(from: IndexSet(integer: 2), to: 0)
        XCTAssertEqual(tm.presets.first?.name, "Deep Work")

        let reloaded = makeManager(clock: clock, defaults: defaults)
        XCTAssertEqual(reloaded.presets.first?.name, "Deep Work")
    }

    func testLoadPresetAutoStartSetting() {
        let clock = FakeClock()
        let tm = makeManager(clock: clock, defaults: makeDefaults())
        tm.autoStartPresets = false
        let focus = tm.presets[0]
        tm.loadPreset(focus)
        XCTAssertEqual(tm.state, .idle)
        XCTAssertEqual(tm.durationSeconds, 1500)

        tm.autoStartPresets = true
        tm.loadPreset(focus)
        XCTAssertEqual(tm.state, .running)
    }

    // MARK: Formatting

    func testFormatting() {
        XCTAssertEqual(TimerManager.formatClock(65), "1:05")
        XCTAssertEqual(TimerManager.formatClock(3661), "1:01:01")
        XCTAssertEqual(TimerManager.formatDuration(1500), "25m")
        XCTAssertEqual(TimerManager.formatDuration(5400), "1h 30m")
        XCTAssertEqual(TimerManager.formatDuration(45), "45s")
    }

    func testPillCountdownShowSecondsSetting() {
        let clock = FakeClock()
        let tm = makeManager(clock: clock, defaults: makeDefaults())
        tm.setDuration(seconds: 1500)
        tm.start()
        tm.showSecondsInPill = true
        XCTAssertEqual(tm.pillCountdownText, "25:00")
        tm.showSecondsInPill = false
        XCTAssertEqual(tm.pillCountdownText, "25m")
    }
}
