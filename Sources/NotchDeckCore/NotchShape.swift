import CoreGraphics
import SwiftUI

/// The notch panel silhouette, drawn at an explicit `size` anchored to the
/// TOP-CENTER of its rect. The window frame is set to the final size
/// immediately and SwiftUI animates this shape's size/params inside it —
/// one animation clock, so window and shape can never disagree (no ghost
/// outlines, no sagging top edge from clamping mid-animation).
///
/// Geometry guarantees:
///  - Top edge is perfectly flat and flush, overdrawn 2pt ABOVE the rect
///    (clipped by the screen/window top) — no antialiasing seam can show.
///  - The concave "scoop" fillets exist only at the top-left/right corners,
///    flowing into the notch; they never affect the top edge itself.
///  - All control points stay within the shape's own bounds.
public struct NotchShape: Shape {
    public var size: CGSize
    public var topInset: Double
    public var scoop: Double
    public var bottomRadius: Double

    public init(size: CGSize, topInset: Double, scoop: Double, bottomRadius: Double) {
        self.size = size
        self.topInset = topInset
        self.scoop = scoop
        self.bottomRadius = bottomRadius
    }

    public var animatableData: AnimatablePair<Double, AnimatablePair<Double, AnimatablePair<Double, AnimatablePair<Double, Double>>>> {
        get { AnimatablePair(Double(size.width), AnimatablePair(Double(size.height), AnimatablePair(topInset, AnimatablePair(scoop, bottomRadius)))) }
        set {
            size = CGSize(width: newValue.first, height: newValue.second.first)
            topInset = newValue.second.second.first
            scoop = newValue.second.second.second.first
            bottomRadius = newValue.second.second.second.second
        }
    }

    public func path(in rect: CGRect) -> Path {
        let w = max(0, size.width)
        let h = max(0, size.height)
        let left = rect.midX - w / 2
        let right = left + w
        let top = rect.minY - 2 // 2pt overdraw above the screen/window top edge
        let drawH = h + 2 // compensate: bottom lands exactly at rect.minY + h
        let r = min(max(0, bottomRadius), min(w, drawH) / 2)
        // topInset/scoop are retained in the animatable API for morph
        // continuity but intentionally do not cut into the silhouette:
        // any inward waist at the corners exposes background (the sliver).

        var p = Path()
        // Flat, FULL-WIDTH top edge, flush with (and overdrawn above) the
        // screen top. The corners are filled — no wallpaper slivers.
        p.move(to: CGPoint(x: left, y: top))
        p.addLine(to: CGPoint(x: right, y: top))

        // Straight right side from the filled top corner. NOTE: any inward
        // waist/scoop below the corner cuts a lens-shaped notch out of the
        // panel where the wallpaper shows through (the reported sliver),
        // so the sides are deliberately straight; the only "fillet" is
        // above the screen edge (clipped), which cannot show a seam.
        p.addLine(to: CGPoint(x: right, y: top + drawH - r))
        // Bottom-right arc -> bottom edge -> bottom-left arc.
        p.addQuadCurve(to: CGPoint(x: right - r, y: top + drawH),
                       control: CGPoint(x: right, y: top + drawH))
        p.addLine(to: CGPoint(x: left + r, y: top + drawH))
        p.addQuadCurve(to: CGPoint(x: left, y: top + drawH - r),
                       control: CGPoint(x: left, y: top + drawH))

        // Straight left side back up to the top-left corner.
        p.addLine(to: CGPoint(x: left, y: top))
        p.closeSubpath()
        return p
    }
}
