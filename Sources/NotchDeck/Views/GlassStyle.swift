import SwiftUI

/// Liquid Glass styling for elements that float INSIDE the black notch
/// shell (tab capsule, cards, buttons, chips, tiles). The outer shell
/// itself is never glass — it must read as the physical notch.
///
/// Resolution (runtime):
///  - toggle off or Reduce Transparency -> solid dark fill + visible border
///  - macOS 26+                         -> real `glassEffect`
///  - macOS 14/15                       -> ultraThinMaterial + specular
///    top highlight + faint inner border
/// Increase Contrast strengthens borders in every mode.
enum GlassMode {
    case liquid
    case material
    case solid
}

struct NotchGlassModifier: ViewModifier {
    var cornerRadius: CGFloat = 12
    var interactive: Bool = false
    var tint: Color? = nil
    var enabled: Bool = true

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private var mode: GlassMode {
        if !enabled || reduceTransparency { return .solid }
        if #available(macOS 26, *) { return .liquid }
        return .material
    }

    func body(content: Content) -> some View {
        Group {
            switch mode {
            case .liquid:
                if #available(macOS 26, *) {
                    content.glassEffect(glassValue, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                } else {
                    materialBody(content)
                }
            case .material:
                materialBody(content)
            case .solid:
                content
                    .background(Color(white: 0.09), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(Color.white.opacity(contrast == .increased ? 0.5 : 0.28),
                                          lineWidth: contrast == .increased ? 1 : 0.5)
                    )
            }
        }
    }

    @available(macOS 26, *)
    private var glassValue: Glass {
        var g = Glass.regular
        if let tint { g = g.tint(tint) }
        if interactive { g = g.interactive(true) }
        return g
    }

    private func materialBody(_ content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                // Specular top highlight: gradient stroke fading downward.
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(colors: [Color.white.opacity(0.38), Color.white.opacity(0.05)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.5
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(contrast == .increased ? 0.4 : 0.12), lineWidth: 0.5)
            )
    }
}

extension View {
    /// Glass card/chip background with concentric corners
    /// (pass the OUTER radius minus padding for inner elements).
    func notchGlass(cornerRadius: CGFloat = 12,
                    interactive: Bool = false,
                    tint: Color? = nil,
                    enabled: Bool = true) -> some View {
        modifier(NotchGlassModifier(cornerRadius: cornerRadius, interactive: interactive, tint: tint, enabled: enabled))
    }

    /// Primary button glass: real Liquid Glass prominent style on macOS 26+,
    /// native bordered-prominent fallback below / when disabled.
    @ViewBuilder
    func notchPrimaryButtonStyle(enabled: Bool, tint: Color?) -> some View {
        if enabled, #available(macOS 26, *) {
            if let tint {
                self.buttonStyle(GlassProminentButtonStyle()).tint(tint)
            } else {
                self.buttonStyle(GlassProminentButtonStyle())
            }
        } else {
            self.buttonStyle(.borderedProminent)
        }
    }
}
