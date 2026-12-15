import AppKit
import Foundation
import Observation

/// Panel state machine (Phase 1). Later phases feed real activities into
/// `hasLiveActivity` from MediaManager / TimerManager; the priority rule
/// (recording > timer > music) lives in the Live Activities phase and will
/// set `hasLiveActivity` accordingly.
@Observable
public final class NotchViewModel {
    // MARK: - State

    public private(set) var state: PanelState = .collapsed

    /// Currently selected expanded-panel tab (Phase 1 placeholder tabs).
    public var selectedTab: Phase1Tab = .home

    /// Pending hover-expand work item, managed by the panel view's
    /// hover handling (kept here so views stay macro-free structs).
    public var hoverWorkItem: DispatchWorkItem?

    /// Whether a live activity is running. When the panel is collapsed or
    /// live, flipping this moves between .collapsed and .live; it never
    /// interrupts an expanded panel.
    public var hasLiveActivity: Bool = false {
        didSet {
            guard state == .collapsed || state == .live else { return }
            transition(to: hasLiveActivity ? .live : .collapsed)
        }
    }

    // MARK: - Settings (persisted)

    public var hoverDelay: Double = 0.25 {
        didSet { UserDefaults.standard.set(hoverDelay, forKey: Keys.hoverDelay) }
    }
    public var hapticsEnabled: Bool = true {
        didSet { UserDefaults.standard.set(hapticsEnabled, forKey: Keys.haptics) }
    }
    public var displayModeRaw: String = DisplayMode.builtIn.rawValue {
        didSet { UserDefaults.standard.set(displayModeRaw, forKey: Keys.displayMode) }
    }
    /// Settings > Appearance: Liquid Glass on macOS 26+ (material fallback
    /// on macOS 14-15; solid fills when off or Reduce Transparency is on).
    public var liquidGlassEnabled: Bool = true {
        didSet { UserDefaults.standard.set(liquidGlassEnabled, forKey: Keys.liquidGlass) }
    }

    /// Trackpad two-finger swipe switches pages in the expanded panel.
    public var swipePagesEnabled: Bool = true {
        didSet { UserDefaults.standard.set(swipePagesEnabled, forKey: Keys.swipePages) }
    }

    /// Desktop-level interactive particle/word wallpaper (opt-in, off by default).
    public var interactiveWallpaperEnabled: Bool = false {
        didSet { UserDefaults.standard.set(interactiveWallpaperEnabled, forKey: Keys.interactiveWallpaper) }
    }

    public var showStatusIcon: Bool = true {
        didSet {
            UserDefaults.standard.set(showStatusIcon, forKey: Keys.showStatusIcon)
            onStatusIconChange?(showStatusIcon)
        }
    }

    public var displayMode: DisplayMode {
        get { DisplayMode(rawValue: displayModeRaw) ?? .builtIn }
        set { displayModeRaw = newValue.rawValue }
    }

    /// Set by the app layer: called after every state change so the
    /// panel controller can animate the window frame in sync.
    public var onStateChange: ((PanelState) -> Void)?
    /// Set by the app layer: toggles the menu-bar status item.
    public var onStatusIconChange: ((Bool) -> Void)?

    private enum Keys {
        static let hoverDelay = "notchdeck.hoverDelay"
        static let haptics = "notchdeck.haptics"
        static let displayMode = "notchdeck.displayMode"
        static let showStatusIcon = "notchdeck.showStatusIcon"
        static let liquidGlass = "notchdeck.liquidGlass"
        static let swipePages = "notchdeck.swipePages"
        static let interactiveWallpaper = "notchdeck.interactiveWallpaper"
    }

    public init() {
        let d = UserDefaults.standard
        if d.object(forKey: Keys.hoverDelay) != nil { hoverDelay = d.double(forKey: Keys.hoverDelay) }
        if d.object(forKey: Keys.haptics) != nil { hapticsEnabled = d.bool(forKey: Keys.haptics) }
        if let m = d.string(forKey: Keys.displayMode) { displayModeRaw = m }
        if d.object(forKey: Keys.showStatusIcon) != nil { showStatusIcon = d.bool(forKey: Keys.showStatusIcon) }
        if d.object(forKey: Keys.liquidGlass) != nil { liquidGlassEnabled = d.bool(forKey: Keys.liquidGlass) }
        if d.object(forKey: Keys.swipePages) != nil { swipePagesEnabled = d.bool(forKey: Keys.swipePages) }
        if d.object(forKey: Keys.interactiveWallpaper) != nil { interactiveWallpaperEnabled = d.bool(forKey: Keys.interactiveWallpaper) }
    }

    // MARK: - Transitions

    public func expand() {
        transition(to: .expanded)
    }

    public func collapse() {
        transition(to: hasLiveActivity ? .live : .collapsed)
    }

    public func toggle() {
        if state == .expanded { collapse() } else { expand() }
    }

    /// Preview helper used by the status menu in Phase 1:
    /// flip the live-activity flag (shows/hides the live pill).
    public func toggleLivePreview() {
        hasLiveActivity.toggle()
    }

    private func transition(to newState: PanelState) {
        guard newState != state else { return }
        state = newState
        if newState == .expanded { performHaptic() }
        onStateChange?(newState)
    }

    private func performHaptic() {
        guard hapticsEnabled else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}
