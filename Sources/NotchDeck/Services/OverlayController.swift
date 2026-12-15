import AppKit
import Foundation
import SwiftUI

/// Full-screen Now Playing overlay in the style of Needle's lock-screen
/// presentation: giant clock/date, blurred-artwork backdrop, huge art or
/// synced-lyrics line, and a floating glass player card.
///
/// Shown automatically while the screen saver runs (and via the status
/// menu / NOTCHDECK_DEMO_OVERLAY=1 for manual testing). Note: ordinary
/// apps cannot draw into the secure lock-screen session itself — this
/// overlay lives at screen-saver level, covering the saver/display-sleep
/// experience like the reference apps do.
@MainActor
final class OverlayController {
    private let mediaManager: MediaManager
    private var window: NSPanel?
    private var observers: [NSObjectProtocol] = []

    private(set) var isVisible = false

    init(mediaManager: MediaManager) {
        self.mediaManager = mediaManager
        // ScreenSaverEngine distributed notifications (no NSWorkspace names exist for these).
        let dnc = DistributedNotificationCenter.default()
        observers.append(dnc.addObserver(forName: Notification.Name("com.apple.screensaver.didstart"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.show() }
        })
        observers.append(dnc.addObserver(forName: Notification.Name("com.apple.screensaver.didstop"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.hide() }
        })
    }

    func tearDown() {
        observers.forEach { DistributedNotificationCenter.default().removeObserver($0) }
        observers = []
        hide()
    }

    func toggle() {
        isVisible ? hide() : show()
    }

    func show() {
        guard !isVisible, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        if window == nil {
            let panel = NSPanel(contentRect: screen.frame,
                                styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered,
                                defer: false)
            panel.level = .screenSaver
            collectionBehaviorFix(panel)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = false
            panel.isReleasedWhenClosed = false
            let hosting = NSHostingView(rootView: NowPlayingOverlayView(media: mediaManager, onClose: { [weak self] in self?.hide() }))
            hosting.frame = screen.frame
            hosting.autoresizingMask = [.width, .height]
            panel.contentView = hosting
            window = panel
        } else if let panel = window, let hosting = panel.contentView as? NSHostingView<NowPlayingOverlayView> {
            hosting.rootView = NowPlayingOverlayView(media: mediaManager, onClose: { [weak self] in self?.hide() })
            panel.setFrame(screen.frame, display: false)
        }
        window?.orderFrontRegardless()
        isVisible = true
    }

    func hide() {
        window?.orderOut(nil)
        isVisible = false
    }

    private func collectionBehaviorFix(_ panel: NSPanel) {
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    }
}
