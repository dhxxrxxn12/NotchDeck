import AppKit
import NotchDeckCore
import SwiftUI
import UserNotifications

/// App entry plumbing: accessory activation policy (no Dock icon), the
/// notch panel controller, the menu-bar status item, and the settings
/// window. The panel itself is owned by PanelController.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let viewModel = NotchViewModel()
    private(set) lazy var mediaManager = MediaManager(viewModel: viewModel)
    private(set) lazy var calendarService = CalendarService()
    private(set) lazy var timerManager = TimerManager()
    private(set) lazy var shelfManager = ShelfManager()
    private(set) lazy var statsManager = StatsManager(sampler: SystemStatsSampler())
    private(set) lazy var clipboardManager = ClipboardManager()
    private(set) lazy var hotkeyManager = HotkeyManager()
    private(set) lazy var colorManager = ColorHistoryManager()
    private(set) lazy var overlayController = OverlayController(mediaManager: mediaManager)
    private(set) lazy var wallpaperController = WallpaperController(mediaManager: mediaManager)
    private var timerPulseUntil: Date?
    private static let notificationRequestedKey = "notchdeck.notificationRequested"

    private var panelController: PanelController?
    private var statusItem: NSStatusItem?
    private var settingsController: SettingsWindowController?
    private var livePreviewItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let controller = PanelController(viewModel: viewModel, mediaManager: mediaManager, calendarService: calendarService, timerManager: timerManager, shelfManager: shelfManager, statsManager: statsManager, clipboardManager: clipboardManager, colorManager: colorManager)
        panelController = controller
        wireTimerAndMediaCallbacks()
        hotkeyManager.onToggle = { [weak self] in self?.viewModel.toggle() }
        mediaManager.start()
        // Debug aid (like NOTCHDECK_DEMO_TRACK): NOTCHDECK_DEMO_TIMER=<seconds>
        // starts a timer on launch so finish behavior can be verified.
        if let raw = ProcessInfo.processInfo.environment["NOTCHDECK_DEMO_TIMER"],
           let secs = Int(raw), secs > 0 {
            timerManager.setDuration(seconds: secs)
            timerManager.start()
        }
        syncLiveActivity()
        observePanelForStats()
        statsManager.setSamplingEnabled(viewModel.state == .expanded && viewModel.selectedTab == .stats)
        // Debug aid: NOTCHDECK_DEMO_STATS=1 launches expanded on the Stats tab.
        if ProcessInfo.processInfo.environment["NOTCHDECK_DEMO_STATS"] != nil {
            viewModel.selectedTab = .stats
            viewModel.expand()
        }
        // Debug aid: NOTCHDECK_DEMO_TAB=<TabName> launches expanded on that tab.
        if let raw = ProcessInfo.processInfo.environment["NOTCHDECK_DEMO_TAB"],
           let tab = Phase1Tab(rawValue: raw) {
            viewModel.selectedTab = tab
            viewModel.expand()
        }
        if ProcessInfo.processInfo.environment["NOTCHDECK_DEMO_OVERLAY"] != nil {
            overlayController.show()
        }
        if ProcessInfo.processInfo.environment["NOTCHDECK_DEMO_WALLPAPER"] != nil {
            viewModel.interactiveWallpaperEnabled = true
        }
        observeWallpaperSetting()
        wallpaperController.setEnabled(viewModel.interactiveWallpaperEnabled)

        viewModel.onStatusIconChange = { [weak self] visible in
            self?.applyStatusItemVisibility(visible)
        }
        applyStatusItemVisibility(viewModel.showStatusIcon)
        controller.show()
    }

    func applicationWillTerminate(_ notification: Notification) {
        panelController?.hide()
        mediaManager.tearDown()
        calendarService.tearDown()
        timerManager.tearDown()
        shelfManager.tearDown()
        statsManager.tearDown()
        clipboardManager.tearDown()
        hotkeyManager.tearDown()
        overlayController.tearDown()
        wallpaperController.tearDown()
    }

    private func observeWallpaperSetting() {
        withObservationTracking {
            _ = viewModel.interactiveWallpaperEnabled
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.wallpaperController.setEnabled(self.viewModel.interactiveWallpaperEnabled)
                self.observeWallpaperSetting()
            }
        }
    }

    /// Stats sampling runs ONLY while expanded AND the Stats tab is
    /// selected; the manager's task is cancelled otherwise (~0 idle cost).
    private func observePanelForStats() {
        withObservationTracking {
            _ = viewModel.state
            _ = viewModel.selectedTab
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.statsManager.setSamplingEnabled(
                    self.viewModel.state == .expanded && self.viewModel.selectedTab == .stats
                )
                self.clipboardManager.setPollingEnabled(
                    self.viewModel.state == .expanded && self.viewModel.selectedTab == .clipboard
                )
                self.panelController?.syncFrame(animated: true) // per-tab dynamic height (Timer / denied row)
                self.observePanelForStats()
            }
        }
    }

    // MARK: - Timer effects + live-activity priority

    /// UNUserNotificationCenter throws an uncaught ObjC exception when the
    /// process has no app bundle (bare SwiftPM binary), so gate all UN use.
    private var isBundledApp: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    private func wireTimerAndMediaCallbacks() {
        if isBundledApp {
            UNUserNotificationCenter.current().delegate = self
        }
        timerManager.onRunningStarted = { [weak self] in
            self?.requestNotificationPermissionIfNeeded()
        }
        timerManager.onStateChange = { [weak self] _ in
            self?.syncLiveActivity()
        }
        timerManager.onFinish = { [weak self] in
            self?.handleTimerFinished()
        }
        mediaManager.onPlayingChange = { [weak self] _ in
            self?.syncLiveActivity()
        }
        mediaManager.onDeniedChange = { [weak self] in
            self?.panelController?.syncFrame(animated: true)
        }
    }

    /// Priority: recording (later phase) > timer > music.
    /// A finished timer pulses in the pill for a few seconds.
    private func syncLiveActivity() {
        let pulseActive = (timerPulseUntil ?? .distantPast) > Date()
        let timerLive = timerManager.state == .running
            || timerManager.state == .paused
            || (timerManager.state == .finished && pulseActive)
        viewModel.hasLiveActivity = timerLive || mediaManager.isPlaying
    }

    private func handleTimerFinished() {
        timerPulseUntil = Date().addingTimeInterval(5)
        syncLiveActivity()
        if timerManager.soundEnabled,
           let sound = NSSound(named: timerManager.soundName) {
            sound.volume = Float(timerManager.soundVolume)
            sound.play()
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        scheduleTimerFinishedNotification()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 5_200_000_000)
            self?.syncLiveActivity()
        }
    }

    private func requestNotificationPermissionIfNeeded() {
        guard isBundledApp else { return }
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.notificationRequestedKey) else { return }
        defaults.set(true, forKey: Self.notificationRequestedKey)
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func scheduleTimerFinishedNotification() {
        guard isBundledApp else { return }
        let content = UNMutableNotificationContent()
        content.title = "Timer Finished"
        content.body = "Your timer is done."
        content.sound = .default
        let request = UNNotificationRequest(identifier: "notchdeck.timer.\(UUID().uuidString)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    // UNUserNotificationCenterDelegate: clicking the notification expands
    // the panel straight to the Timer tab.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        await MainActor.run {
            viewModel.selectedTab = .timer
            viewModel.expand()
        }
    }

    // MARK: - Status item

    private func applyStatusItemVisibility(_ visible: Bool) {
        if visible {
            guard statusItem == nil else { return }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            if let button = item.button {
                button.image = NSImage(systemSymbolName: "rectangle.fill.on.rectangle.fill", accessibilityDescription: "NotchDeck")
                button.image?.isTemplate = true
                button.target = self
                button.action = #selector(statusItemClicked)
                button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            }
            statusItem = item
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    @objc private func statusItemClicked() {
        // Left-click toggles the panel; right-click (or control-click via the
        // menu below) opens the menu. We build the menu on every click so
        // the live-preview checkmark is always current.
        let event = NSApp.currentEvent
        if event?.type == .rightMouseDown {
            showStatusMenu()
        } else {
            viewModel.toggle()
        }
    }

    private func showStatusMenu() {
        guard let button = statusItem?.button else { return }
        let menu = NSMenu()
        let toggleItem = NSMenuItem(title: "Toggle Panel", action: #selector(togglePanel), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let preview = NSMenuItem(title: "Preview Live Activity", action: #selector(toggleLivePreview), keyEquivalent: "")
        preview.target = self
        preview.state = viewModel.hasLiveActivity ? .on : .off
        livePreviewItem = preview
        menu.addItem(preview)

        let overlayItem = NSMenuItem(title: "Now Playing Overlay", action: #selector(toggleOverlay), keyEquivalent: "")
        overlayItem.target = self
        overlayItem.state = overlayController.isVisible ? .on : .off
        menu.addItem(overlayItem)

        menu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        let quit = NSMenuItem(title: "Quit NotchDeck", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func togglePanel() { viewModel.toggle() }

    @objc private func toggleLivePreview() {
        viewModel.toggleLivePreview()
        livePreviewItem?.state = viewModel.hasLiveActivity ? .on : .off
        if viewModel.hasLiveActivity {
            panelController?.syncFrame(animated: true)
        }
    }

    @objc private func toggleOverlay() {
        overlayController.toggle()
    }

    @objc private func openSettings() {
        if settingsController == nil {
            settingsController = SettingsWindowController(viewModel: viewModel, timerManager: timerManager, shelfManager: shelfManager, statsManager: statsManager, mediaManager: mediaManager, calendarService: calendarService, hotkeyManager: hotkeyManager)
        }
        settingsController?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
