import AppKit
import SwiftUI

/// NSHostingView that is a real NSDraggingDestination. SwiftUI's own
/// `.onDrop` is unreliable in a tiny non-activating panel, so drop
/// detection/acceptance lives at the AppKit level (the panel's content
/// view registers for dragged types; callbacks are wired by
/// PanelController, which also handles proximity-based auto-expand).
final class DragHostingView<Content: View>: NSHostingView<Content> {
    var onDragEntered: (() -> Void)?
    var onDragExited: (() -> Void)?
    var onPerformDrag: ((NSDraggingInfo) -> Bool)?

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        onDragEntered?()
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDragExited?()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onPerformDrag?(sender) ?? false
    }
}
