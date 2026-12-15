import AppKit
import Foundation
import SwiftUI

/// Owns the desktop-level interactive wallpaper window:
/// level just below desktop icons, above the system wallpaper
/// (`CGWindowLevelForKey(.desktopIconWindow) - 1`), borderless,
/// click-through. Shown/hidden from the Settings toggle (observed via
/// the view model), paused on display sleep, restored on wake.
@MainActor
final class WallpaperController {
    private let mediaManager: MediaManager
    private var window: NSPanel?
    private var observers: [NSObjectProtocol] = []
    private(set) var isVisible = false
    private var userEnabled = false

    init(mediaManager: MediaManager) {
        self.mediaManager = mediaManager
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.hide() }
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshVisibility() }
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.hide() }
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshVisibility() }
        })
    }

    func tearDown() {
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []
        hide()
    }

    /// Called by AppDelegate whenever the toggle (or launch state) changes.
    func setEnabled(_ enabled: Bool) {
        userEnabled = enabled
        enabled ? show() : hide()
    }

    private func refreshVisibility() {
        if userEnabled { show() }
    }

    func show() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        if window == nil {
            let panel = NSPanel(contentRect: screen.frame,
                                styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered,
                                defer: false)
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)
            panel.collectionBehavior = [.stationary]
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true // pointer influence is read globally; clicks pass through
            panel.isReleasedWhenClosed = false
            let hosting = NSHostingView(rootView: InteractiveWallpaperView(media: mediaManager))
            hosting.frame = screen.frame
            hosting.autoresizingMask = [.width, .height]
            panel.contentView = hosting
            window = panel
        } else {
            window?.setFrame(screen.frame, display: false)
            if let hosting = window?.contentView as? NSHostingView<InteractiveWallpaperView> {
                hosting.rootView = InteractiveWallpaperView(media: mediaManager)
            }
        }
        window?.orderFrontRegardless()
        isVisible = true
    }

    func hide() {
        window?.orderOut(nil)
        isVisible = false
    }
}
