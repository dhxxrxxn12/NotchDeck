import AppKit
import NotchDeckCore
import ServiceManagement
import SwiftUI

/// Plain titled window hosting the SwiftUI settings form. In a bundled
/// Xcode build this is a normal window; in the SwiftPM binary it still
/// presents fine (window chrome is AppKit-provided).
@MainActor
final class SettingsWindowController: NSWindowController {
    init(viewModel: NotchViewModel, timerManager: TimerManager, shelfManager: ShelfManager, statsManager: StatsManager, mediaManager: MediaManager, calendarService: CalendarService, hotkeyManager: HotkeyManager) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 420),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "NotchDeck Settings"
        window.isReleasedWhenClosed = false
        window.center()
        let hosting = NSHostingView(rootView: SettingsView(viewModel: viewModel, timer: timerManager, shelf: shelfManager, stats: statsManager, media: mediaManager, calendar: calendarService, hotkey: hotkeyManager))
        window.contentView = hosting
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

struct SettingsView: View {
    @Bindable var viewModel: NotchViewModel
    @Bindable var timer: TimerManager
    @Bindable var shelf: ShelfManager
    @Bindable var stats: StatsManager
    @Bindable var media: MediaManager
    @Bindable var calendar: CalendarService
    var hotkey: HotkeyManager
    // Manual State backing (no @State macro — see README "CLT build note").
    private var _launchAtLogin: State<Bool>
    private var _launchError: State<String?>
    private var _recording: State<Bool>

    init(viewModel: NotchViewModel, timer: TimerManager, shelf: ShelfManager, stats: StatsManager, media: MediaManager, calendar: CalendarService, hotkey: HotkeyManager) {
        self.viewModel = viewModel
        self.timer = timer
        self.shelf = shelf
        self.stats = stats
        self.media = media
        self.calendar = calendar
        self.hotkey = hotkey
        _launchAtLogin = State(initialValue: SMAppService.mainApp.status == .enabled)
        _launchError = State(initialValue: nil)
        _recording = State(initialValue: false)
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(get: { _launchAtLogin.wrappedValue }, set: { _launchAtLogin.wrappedValue = $0 })
    }

    var body: some View {
        Form {
            Section("General") {
                Toggle("Launch at login", isOn: launchAtLoginBinding)
                    .onChange(of: _launchAtLogin.wrappedValue) { _, newValue in
                        do {
                            if newValue {
                                try SMAppService.mainApp.register()
                            } else {
                                try SMAppService.mainApp.unregister()
                            }
                            _launchError.wrappedValue = nil
                        } catch {
                            _launchError.wrappedValue = error.localizedDescription
                            _launchAtLogin.wrappedValue = SMAppService.mainApp.status == .enabled
                        }
                    }
                if let launchError = _launchError.wrappedValue {
                    Text("Launch at login unavailable: \(launchError)")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                }
                Picker("Show panel on", selection: $viewModel.displayModeRaw) {
                    ForEach(DisplayMode.allCases, id: \.rawValue) { mode in
                        Text(mode.rawValue).tag(mode.rawValue)
                    }
                }
                Slider(value: $viewModel.hoverDelay, in: 0...1, step: 0.05) {
                    Text("Hover delay")
                } minimumValueLabel: {
                    Text("0s")
                } maximumValueLabel: {
                    Text("1s")
                }
                Toggle("Haptics on expand", isOn: $viewModel.hapticsEnabled)
                Toggle("Show menu-bar icon", isOn: $viewModel.showStatusIcon)
            }

            Section("Appearance") {
                Toggle("Liquid Glass", isOn: $viewModel.liquidGlassEnabled)
                Text("Real Liquid Glass on macOS 26+; material glass on macOS 14–15. Reduce Transparency in Accessibility always wins (solid fills).")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Toggle("Swipe between pages (trackpad)", isOn: $viewModel.swipePagesEnabled)
                Toggle("Interactive wallpaper (particles + lyric words)", isOn: $viewModel.interactiveWallpaperEnabled)
                Text("Desktop-level only (below icons, above the system wallpaper). Pauses when the display sleeps. This is not a lock-screen widget — macOS has no lock-screen API for ordinary apps.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section("Timer") {
                Toggle("Sound on finish", isOn: $timer.soundEnabled)
                Picker("Finish sound", selection: $timer.soundName) {
                    ForEach(["Glass", "Ping", "Submarine", "Funk", "Hero", "Basso"], id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .disabled(!timer.soundEnabled)
                Slider(value: $timer.soundVolume, in: 0...1, step: 0.05) {
                    Text("Volume")
                }
                .disabled(!timer.soundEnabled)
                Toggle("Auto-start presets", isOn: $timer.autoStartPresets)
                Toggle("Show seconds in pill", isOn: $timer.showSecondsInPill)
            }

            Section("Shelf") {
                Toggle("Auto-expand on drag", isOn: $shelf.autoExpandOnDrag)
                Toggle("Remove after drag out", isOn: $shelf.removeAfterDragOut)
                Slider(value: $shelf.maxStorageGB, in: 0.25...10, step: 0.25) {
                    Text("Max copied storage (\(shelf.maxStorageGB, specifier: "%.2f") GB)")
                }
                Picker("Auto-clear older than", selection: $shelf.autoClearDays) {
                    Text("Never").tag(0)
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                }
                Button("Clear All Shelf Items…", role: .destructive) {
                    shelf.clearAll()
                }
                Text("Copied storage used: \(shelf.formattedBytes(shelf.copiedBytes)) of \(shelf.formattedBytes(shelf.capBytes))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section("Stats") {
                Toggle("CPU card", isOn: $stats.showCPU)
                Toggle("Memory card", isOn: $stats.showMemory)
                Toggle("GPU card", isOn: $stats.showGPU)
                Toggle("Network card", isOn: $stats.showNetwork)
                Toggle("Disk card", isOn: $stats.showDisk)
                Picker("Sample interval", selection: $stats.sampleIntervalSeconds) {
                    Text("1 second").tag(1)
                    Text("2 seconds").tag(2)
                    Text("5 seconds").tag(5)
                }
                Picker("Network units", selection: $stats.useBits) {
                    Text("Bytes").tag(false)
                    Text("Bits").tag(true)
                }
                Picker("Network interface", selection: $stats.networkFilterRaw) {
                    ForEach(NetworkInterfaceFilter.allCases, id: \.rawValue) { filter in
                        Text(filter.rawValue).tag(filter.rawValue)
                    }
                }
            }

            Section("Media") {
                LabeledContent("Apple Music", value: media.isProviderRunning(.appleMusic) ? "Running" : "Not running")
                LabeledContent("Spotify", value: media.isProviderRunning(.spotify) ? "Running" : "Not running")
                if let denied = media.deniedSource {
                    HStack(spacing: 7) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text("\(denied.rawValue) automation denied")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Open Settings") { media.openAutomationSettings() }
                            .controlSize(.small)
                    }
                }
                Text("Automation is requested lazily the first time a running player is detected. Favorites: native on Apple Music, stored locally for Spotify. Lyrics: Apple Music only.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section("Calendar") {
                LabeledContent("Access", value: calendar.permission == .granted ? "Granted" : calendar.permission == .denied ? "Denied" : "Not asked yet")
                if calendar.permission == .unknown {
                    Button("Allow Calendar Access") { Task { await calendar.requestAccess() } }
                }
                if calendar.permission == .denied {
                    Text("Enable NotchDeck in System Settings → Privacy → Calendars.")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            }

            Section("Shortcuts") {
                LabeledContent("Toggle panel", value: hotkey.displayShortcut)
                Button(_recording.wrappedValue ? "Press a key combination… (Esc cancels)" : "Record Shortcut…") {
                    if _recording.wrappedValue {
                        hotkey.cancelCapture()
                        _recording.wrappedValue = false
                    } else {
                        _recording.wrappedValue = true
                        hotkey.beginCapture { keyCode, mask in
                            hotkey.apply(keyCode: keyCode, modifiers: mask)
                            _recording.wrappedValue = false
                        }
                    }
                }
                Button("Reset to ⌘⌥N") {
                    hotkey.apply(keyCode: 45, modifiers: 256 + 2048)
                }
                .controlSize(.small)
            }

            Section("About") {
                LabeledContent("Version", value: "Phase 1 (panel + states)")
                Text("Home, Shelf, Timer, Stats, Calendar, Color Picker, Clipboard and full Settings arrive in later phases, in that order.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 420)
    }
}
