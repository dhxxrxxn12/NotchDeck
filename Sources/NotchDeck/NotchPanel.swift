import AppKit

/// Borderless, transparent, non-activating panel that hosts the island.
/// Level and collection behavior per spec: floats above the menu bar level,
/// joins all Spaces, shows in fullscreen spaces, stationary.
final class NotchPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = false
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
    }

    /// Non-activating panels still need key focus to receive clicks reliably
    /// (buttons, sliders) without activating the app.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
