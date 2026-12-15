import Foundation
import Observation

// MARK: - Clock (injected for tests; production uses the wall clock,
// which advances correctly across sleep/wake because the timer is
// deadline-based, never tick-counted)

/// A source of "now". Tests inject a fake clock they advance manually —
/// including jumps that simulate sleep (advance >> duration in one step),
/// which a deadline-based timer handles correctly by construction.
public protocol TimerClock: AnyObject {
    var now: Date { get }
}

public final class SystemTimerClock: TimerClock {
    public init() {}
    public var now: Date { Date() }
}

// MARK: - Presets

public struct TimerPreset: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var durationSeconds: Int
    /// Hex color string (e.g. "#FF9F0A") for the row dot.
    public var colorHex: String

    public init(id: UUID = UUID(), name: String, durationSeconds: Int, colorHex: String) {
        self.id = id
        self.name = name
        self.durationSeconds = durationSeconds
        self.colorHex = colorHex
    }

    public static let defaults: [TimerPreset] = [
        TimerPreset(name: "Focus", durationSeconds: 25 * 60, colorHex: "#FF9F0A"),
        TimerPreset(name: "Break", durationSeconds: 5 * 60, colorHex: "#30D158"),
        TimerPreset(name: "Deep Work", durationSeconds: 50 * 60, colorHex: "#BF5AF2"),
    ]

    /// "25m", "5m", "1h 30m", "45s"
    public var durationLabel: String {
        TimerManager.formatDuration(durationSeconds)
    }
}

// MARK: - TimerManager

public enum TimerState: String, Equatable, Sendable {
    case idle
    case running
    case paused
    case finished
}

/// Pure countdown state machine. No audio, notifications, or UI in here —
/// the app layer subscribes via callbacks (`onFinish`, `onRunningStarted`,
/// `onStateChange`) and performs side effects.
///
/// Accuracy model: `endDate` is absolute. Remaining time is always
/// `endDate - clock.now`, never a tick counter, so sleep/wake and UI
/// hiding cannot drift the timer. A single 0.25s task exists only to
/// notice the deadline (and refresh UIs); it is cancelled whenever the
/// timer is not running.
@MainActor
@Observable
public final class TimerManager {
    // MARK: Observable state

    public private(set) var state: TimerState = .idle

    /// Incremented on every tick so views reading `remaining`/`progress`
    /// (computed from the deadline) redraw at tick cadence.
    public private(set) var tickRevision: Int = 0

    /// Stepper values, clamped on assignment (0-99h, 0-59m, 0-59s).
    /// Computed over tracked storage: clamping in a setter (a didSet
    /// self-assignment recurses infinitely on @Observable properties).
    private var hoursStorage: Int = 0
    private var minutesStorage: Int = 25
    private var secondsStorage: Int = 0

    public var hours: Int {
        get { hoursStorage }
        set { hoursStorage = min(99, max(0, newValue)) }
    }
    public var minutes: Int {
        get { minutesStorage }
        set { minutesStorage = min(59, max(0, newValue)) }
    }
    public var seconds: Int {
        get { secondsStorage }
        set { secondsStorage = min(59, max(0, newValue)) }
    }

    public private(set) var totalDuration: TimeInterval = 0
    public private(set) var presets: [TimerPreset] = []

    // MARK: Settings (persisted)

    public var autoStartPresets: Bool = false {
        didSet { defaults.set(autoStartPresets, forKey: Keys.autoStartPresets) }
    }
    public var soundEnabled: Bool = true {
        didSet { defaults.set(soundEnabled, forKey: Keys.soundEnabled) }
    }
    public var soundName: String = "Glass" {
        didSet { defaults.set(soundName, forKey: Keys.soundName) }
    }
    public var soundVolume: Double = 0.8 {
        didSet { defaults.set(min(1, max(0, soundVolume)), forKey: Keys.soundVolume) }
    }
    public var showSecondsInPill: Bool = true {
        didSet { defaults.set(showSecondsInPill, forKey: Keys.showSecondsInPill) }
    }

    // MARK: App-layer callbacks

    /// Fired once when a running timer reaches zero (not on restore-expired).
    public var onFinish: (() -> Void)?
    /// Fired every time a timer transitions into running (start/resume).
    public var onRunningStarted: (() -> Void)?
    /// Fired on every state transition.
    public var onStateChange: ((TimerState) -> Void)?

    // MARK: Private

    private let clock: TimerClock
    private let defaults: UserDefaults
    private var endDate: Date?
    private var remainingWhenPaused: TimeInterval?
    private var tickTask: Task<Void, Never>?

    private enum Keys {
        static let presets = "notchdeck.timer.presets"
        static let autoStartPresets = "notchdeck.timer.autoStartPresets"
        static let soundEnabled = "notchdeck.timer.soundEnabled"
        static let soundName = "notchdeck.timer.soundName"
        static let soundVolume = "notchdeck.timer.soundVolume"
        static let showSecondsInPill = "notchdeck.timer.showSecondsInPill"
        static let persistedEndDate = "notchdeck.timer.endDate"
        static let persistedTotal = "notchdeck.timer.totalDuration"
        static let persistedState = "notchdeck.timer.persistedState"
        static let persistedRemaining = "notchdeck.timer.remainingWhenPaused"
    }

    public init(clock: TimerClock = SystemTimerClock(), defaults: UserDefaults = .standard) {
        self.clock = clock
        self.defaults = defaults

        // Settings (didSet does not fire during init, so assign then persist-guard).
        if defaults.object(forKey: Keys.autoStartPresets) != nil {
            autoStartPresets = defaults.bool(forKey: Keys.autoStartPresets)
        }
        if defaults.object(forKey: Keys.soundEnabled) != nil {
            soundEnabled = defaults.bool(forKey: Keys.soundEnabled)
        }
        if let name = defaults.string(forKey: Keys.soundName) { soundName = name }
        if defaults.object(forKey: Keys.soundVolume) != nil {
            soundVolume = defaults.double(forKey: Keys.soundVolume)
        }
        if defaults.object(forKey: Keys.showSecondsInPill) != nil {
            showSecondsInPill = defaults.bool(forKey: Keys.showSecondsInPill)
        }

        loadPresets()
        restorePersistedTimer()
    }

    /// Cancel the tick task. Called by the app layer on termination
    /// (deinit of a @MainActor class is nonisolated).
    public func tearDown() {
        tickTask?.cancel()
        tickTask = nil
    }

    // MARK: - Derived values

    public var durationSeconds: Int { hours * 3600 + minutes * 60 + seconds }

    /// Start is disabled at 00:00:00 in idle; a paused timer can always resume.
    public var canStart: Bool {
        state == .paused || durationSeconds > 0
    }

    public var remaining: TimeInterval {
        switch state {
        case .running:
            guard let endDate else { return 0 }
            return max(0, endDate.timeIntervalSince(clock.now))
        case .paused:
            return max(0, remainingWhenPaused ?? 0)
        case .finished:
            return 0
        case .idle:
            return TimeInterval(durationSeconds)
        }
    }

    /// Fraction of the timer remaining (1 = just started, 0 = done).
    public var progress: Double {
        guard totalDuration > 0 else { return 0 }
        return min(1, max(0, remaining / totalDuration))
    }

    /// Pill-friendly countdown text, honoring the show-seconds setting.
    public var pillCountdownText: String {
        let r = remaining
        if showSecondsInPill || r < 60 {
            return Self.formatClock(r)
        }
        if r >= 3600 {
            let h = Int(r / 3600), m = Int((r - Double(h * 3600)) / 60)
            return "\(h)h \(String(format: "%02d", m))m"
        }
        return "\(Int((r / 60).rounded(.up)))m"
    }

    // MARK: - Duration editing

    public func setDuration(seconds: Int) {
        let clamped = min(99 * 3600 + 59 * 60 + 59, max(0, seconds))
        hours = clamped / 3600
        minutes = (clamped % 3600) / 60
        secondsValue = clamped % 60
    }

    // `seconds` is taken by the stepper property; use a distinct internal setter name.
    private var secondsValue: Int {
        get { seconds }
        set { seconds = newValue }
    }

    // MARK: - Controls

    public func start() {
        switch state {
        case .paused:
            guard let remainingWhenPaused, remainingWhenPaused > 0 else { reset(); return }
            totalDuration = max(totalDuration, remainingWhenPaused)
            endDate = clock.now.addingTimeInterval(remainingWhenPaused)
        case .idle, .finished:
            guard durationSeconds > 0 else { return }
            totalDuration = TimeInterval(durationSeconds)
            remainingWhenPaused = nil
            endDate = clock.now.addingTimeInterval(totalDuration)
        case .running:
            return
        }
        transition(to: .running)
        persistRunning()
        startTicking()
        onRunningStarted?()
    }

    public func pause() {
        guard state == .running, let endDate else { return }
        remainingWhenPaused = max(0, endDate.timeIntervalSince(clock.now))
        stopTicking()
        transition(to: .paused)
        persistPaused()
    }

    public func reset() {
        stopTicking()
        endDate = nil
        remainingWhenPaused = nil
        totalDuration = 0
        clearPersisted()
        transition(to: .idle)
    }

    /// Load a preset into the steppers; auto-starts when the setting is on
    /// (or when `autoStart` is explicitly passed).
    public func loadPreset(_ preset: TimerPreset, autoStart: Bool? = nil) {
        setDuration(seconds: preset.durationSeconds)
        let shouldAutoStart = autoStart ?? autoStartPresets
        if shouldAutoStart {
            start()
        } else {
            stopTicking()
            endDate = nil
            remainingWhenPaused = nil
            totalDuration = 0
            clearPersisted()
            transition(to: .idle)
        }
    }

    // MARK: - Presets CRUD (persisted in UserDefaults; array order = display order)

    @discardableResult
    public func addPreset(name: String, durationSeconds: Int, colorHex: String) -> TimerPreset {
        let preset = TimerPreset(name: name, durationSeconds: max(1, durationSeconds), colorHex: colorHex)
        presets.append(preset)
        persistPresets()
        return preset
    }

    public func updatePreset(id: UUID, name: String, durationSeconds: Int, colorHex: String) {
        guard let idx = presets.firstIndex(where: { $0.id == id }) else { return }
        presets[idx].name = name
        presets[idx].durationSeconds = max(1, durationSeconds)
        presets[idx].colorHex = colorHex
        persistPresets()
    }

    public func deletePreset(id: UUID) {
        presets.removeAll { $0.id == id }
        persistPresets()
    }

    public func movePreset(from source: IndexSet, to destination: Int) {
        presets.move(fromOffsets: source, toOffset: destination)
        persistPresets()
    }

    private func loadPresets() {
        if let data = defaults.data(forKey: Keys.presets),
           let decoded = try? JSONDecoder().decode([TimerPreset].self, from: data) {
            presets = decoded
        } else {
            presets = TimerPreset.defaults
            persistPresets()
        }
    }

    private func persistPresets() {
        if let data = try? JSONEncoder().encode(presets) {
            defaults.set(data, forKey: Keys.presets)
        }
    }

    // MARK: - Ticking

    private func startTicking() {
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                self.tick()
                if self.state != .running { break }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }

    private func stopTicking() {
        tickTask?.cancel()
        tickTask = nil
    }

    /// Exposed for tests / sleep-wake refresh: checks the deadline now.
    public func refresh() {
        tick()
    }

    private func tick() {
        tickRevision += 1
        guard state == .running, let endDate else { return }
        if clock.now >= endDate {
            finish()
        }
    }

    private func finish() {
        endDate = nil
        remainingWhenPaused = nil
        stopTicking()
        transition(to: .finished)
        persistFinished()
        onFinish?()
    }

    private func transition(to newState: TimerState) {
        guard newState != state else { return }
        state = newState
        onStateChange?(newState)
    }

    // MARK: - Persistence across launches

    private func persistRunning() {
        guard let endDate else { return }
        defaults.set(endDate.timeIntervalSinceReferenceDate, forKey: Keys.persistedEndDate)
        defaults.set(totalDuration, forKey: Keys.persistedTotal)
        defaults.set(TimerState.running.rawValue, forKey: Keys.persistedState)
        defaults.removeObject(forKey: Keys.persistedRemaining)
    }

    private func persistPaused() {
        defaults.removeObject(forKey: Keys.persistedEndDate)
        defaults.set(totalDuration, forKey: Keys.persistedTotal)
        defaults.set(TimerState.paused.rawValue, forKey: Keys.persistedState)
        defaults.set(remainingWhenPaused ?? 0, forKey: Keys.persistedRemaining)
    }

    private func persistFinished() {
        defaults.removeObject(forKey: Keys.persistedEndDate)
        defaults.set(totalDuration, forKey: Keys.persistedTotal)
        defaults.set(TimerState.finished.rawValue, forKey: Keys.persistedState)
        defaults.removeObject(forKey: Keys.persistedRemaining)
    }

    private func clearPersisted() {
        defaults.removeObject(forKey: Keys.persistedEndDate)
        defaults.removeObject(forKey: Keys.persistedTotal)
        defaults.removeObject(forKey: Keys.persistedState)
        defaults.removeObject(forKey: Keys.persistedRemaining)
    }

    private func restorePersistedTimer() {
        guard let raw = defaults.string(forKey: Keys.persistedState),
              let saved = TimerState(rawValue: raw) else { return }
        totalDuration = defaults.double(forKey: Keys.persistedTotal)
        switch saved {
        case .running:
            let endTs = defaults.double(forKey: Keys.persistedEndDate)
            guard endTs > 0 else { return }
            let restoredEnd = Date(timeIntervalSinceReferenceDate: endTs)
            endDate = restoredEnd
            if restoredEnd > clock.now {
                // Still running: resume silently (no onRunningStarted).
                state = .running
                startTicking()
            } else {
                // Ended while the app was gone: mark finished, do NOT
                // fire onFinish (no chime/notification at launch).
                state = .finished
                endDate = nil
                persistFinished()
            }
        case .paused:
            remainingWhenPaused = defaults.double(forKey: Keys.persistedRemaining)
            setDuration(seconds: Int((remainingWhenPaused ?? 0).rounded()))
            state = .paused
        case .finished:
            state = .finished
        case .idle:
            break
        }
    }

    // MARK: - Formatting (pure, tested)

    public nonisolated static func formatClock(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval.rounded(.up)))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    public nonisolated static func formatDuration(_ seconds: Int) -> String {
        if seconds >= 3600 {
            let h = seconds / 3600, m = (seconds % 3600) / 60
            return m == 0 ? "\(h)h" : "\(h)h \(m)m"
        }
        if seconds >= 60 { return "\(seconds / 60)m" }
        return "\(seconds)s"
    }
}
