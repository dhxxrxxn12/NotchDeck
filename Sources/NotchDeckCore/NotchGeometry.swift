import CoreGraphics
import Foundation

/// The three panel states. Case names mirror the spec:
/// collapsed (merged with the notch) / live activity (pill slightly wider
/// than the notch) / expanded (full hanging panel).
public enum PanelState: Equatable {
    case collapsed
    case live
    case expanded
}

/// Which display the panel should live on (Settings > General).
public enum DisplayMode: String, CaseIterable, Sendable {
    case builtIn = "Built-in Display"
    case mouse = "Mouse Display"
    case primary = "Primary Display"
}

/// Pure, testable geometry: given a screen rect and the detected (or
/// simulated) notch size, compute panel sizes, frames, and shape params
/// for every state. No AppKit screen access lives here.
public struct NotchGeometry: Equatable {
    /// Physical notch size, or the simulated pill size on notch-less screens.
    public var notchSize: CGSize
    /// True when `notchSize` is the simulated fallback pill.
    public var isSimulated: Bool
    /// Expanded panel size (spec: ~640×180pt hanging from the notch).
    public var expandedSize: CGSize

    public init(notchSize: CGSize, isSimulated: Bool, expandedSize: CGSize = CGSize(width: 640, height: 180)) {
        self.notchSize = notchSize
        self.isSimulated = isSimulated
        self.expandedSize = expandedSize
    }

    /// Simulated pill used on external / notch-less displays.
    public static let simulatedNotchSize = CGSize(width: 190, height: 32)

    public func size(for state: PanelState) -> CGSize {
        switch state {
        case .collapsed:
            return notchSize
        case .live:
            // Slightly wider than the notch: content sits in the wings.
            return CGSize(width: notchSize.width + 176, height: notchSize.height)
        case .expanded:
            return expandedSize
        }
    }

    /// Frame pinned top-center of the given screen (screen rect in AppKit
    /// coordinates, origin bottom-left).
    public func frame(for state: PanelState, in screen: CGRect) -> CGRect {
        let s = size(for: state)
        return CGRect(x: screen.midX - s.width / 2,
                      y: screen.maxY - s.height,
                      width: s.width,
                      height: s.height)
    }

    /// Animatable shape parameters for a state.
    /// - `topInset`: how far the top edge is inset from the panel sides
    ///   (expanded: the panel wings extend past the notch).
    /// - `scoop`: height of the concave fillet where the expanded panel
    ///   flows out of the notch sides.
    /// - `bottomRadius`: bottom corner radius.
    public func shapeParams(for state: PanelState) -> (topInset: Double, scoop: Double, bottomRadius: Double) {
        switch state {
        case .collapsed:
            // Merged with the physical notch (or the simulated pill).
            return (0, 0, isSimulated ? notchSize.height / 2 : min(10, notchSize.height / 2))
        case .live:
            return (0, 0, notchSize.height / 2)
        case .expanded:
            let inset = max(0, (expandedSize.width - notchSize.width) / 2)
            return (inset, 18, 24)
        }
    }

    /// Horizontal padding that keeps live-activity content in the wings
    /// (outside the physical notch) in the live state.
    public var liveSidePadding: Double {
        max(0, (size(for: .live).width - notchSize.width) / 2)
    }
}
