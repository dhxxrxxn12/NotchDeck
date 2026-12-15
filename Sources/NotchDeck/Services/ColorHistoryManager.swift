import AppKit
import Foundation
import NotchDeckCore
import Observation

/// Recent-colors history (max 20, persisted) + screen eyedropper via
/// NSColorSampler, with a native color-well fallback in the view.
@MainActor
@Observable
final class ColorHistoryManager {
    private(set) var colors: [RecentColor] = []
    /// The most recently picked/selected color (preview swatch).
    var currentHex: String = "#FF9F0A"

    private let defaults: UserDefaults
    private let key = "notchdeck.colorHistory"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([RecentColor].self, from: data) {
            colors = decoded
            if let first = decoded.first { currentHex = first.hex }
        }
    }

    func add(_ hex: String) {
        let normalized = ColorHistoryLogic.normalized(hex)
        currentHex = normalized
        colors = ColorHistoryLogic.adding(normalized, to: colors)
        persist()
    }

    func remove(id: UUID) {
        colors = ColorHistoryLogic.removing(id: id, from: colors)
        persist()
    }

    func clear() {
        colors = []
        persist()
    }

    func copyHex(_ hex: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(hex, forType: .string)
        currentHex = hex
    }

    /// Screen eyedropper: user clicks anywhere on screen to sample.
    /// Completion fires with nil if the user cancels (Esc/right-click).
    func pickFromScreen() {
        Task { @MainActor in
            let sampler = NSColorSampler()
            if let color = await sampler.sample() {
                add(Self.hexString(from: color))
            }
        }
    }

    static func hexString(from color: NSColor) -> String {
        guard let rgb = color.usingColorSpace(.deviceRGB) else { return "#000000" }
        return String(format: "#%02X%02X%02X",
                      Int((rgb.redComponent * 255).rounded()),
                      Int((rgb.greenComponent * 255).rounded()),
                      Int((rgb.blueComponent * 255).rounded()))
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(colors) {
            defaults.set(data, forKey: key)
        }
    }
}
