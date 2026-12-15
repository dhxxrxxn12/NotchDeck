import AppKit
import NotchDeckCore
import SwiftUI

/// Color Picker tab: screen eyedropper (NSColorSampler), a native color
/// well fallback, and the recent-colors history (click to copy hex).
struct ColorPickerView: View {
    @Bindable var colors: ColorHistoryManager
    var liquidGlassEnabled: Bool = true

    // Manual State backing (no @State macro — CLT build note).
    private var _wellColor: State<Color>

    init(colors: ColorHistoryManager, liquidGlassEnabled: Bool = true) {
        self.colors = colors
        self.liquidGlassEnabled = liquidGlassEnabled
        _wellColor = State(initialValue: Color(hex: "#FF9F0A"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                // Current color preview
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(hex: colors.currentHex))
                    .frame(width: 52, height: 52)
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5))
                    .shadow(color: Color(hex: colors.currentHex).opacity(0.5), radius: 10, y: 3)

                VStack(alignment: .leading, spacing: 4) {
                    Text(colors.currentHex)
                        .font(.system(size: 16, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                    HStack(spacing: 10) {
                        Button {
                            colors.pickFromScreen()
                        } label: {
                            Label("Pick from Screen", systemImage: "eyedropper")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .notchPrimaryButtonStyle(enabled: liquidGlassEnabled, tint: Color(hex: colors.currentHex))
                        ColorPicker("Custom", selection: _wellColor.wrappedValueBindingForColorPicker(colors: colors))
                            .labelsHidden()
                            .help("Custom color")
                        Button("Add") { colors.add(_wellColor.wrappedValue.hexString) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                Spacer()
            }

            if colors.colors.isEmpty {
                HStack(spacing: 7) {
                    Image(systemName: "eyedropper")
                        .foregroundStyle(Color.white.opacity(0.55))
                    Text("Picked colors will appear here — click the eyedropper and click anywhere on screen.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.white.opacity(0.6))
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(colors.colors) { entry in
                            swatch(entry)
                        }
                    }
                    .padding(.vertical, 2)
                }
                HStack {
                    Text("\(colors.colors.count) recent · click to copy hex")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color.white.opacity(0.45))
                    Spacer()
                    Button("Clear") { colors.clear() }
                        .buttonStyle(.plain)
                        .font(.system(size: 10))
                        .foregroundStyle(Color.red.opacity(0.85))
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func swatch(_ entry: RecentColor) -> some View {
        VStack(spacing: 4) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(hex: entry.hex))
                    .frame(width: 44, height: 44)
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.2), lineWidth: 0.5))
                Button { colors.remove(id: entry.id) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.85))
                        .background(Circle().fill(Color.black.opacity(0.55)))
                }
                .buttonStyle(.plain)
                .offset(x: 4, y: -4)
            }
            Text(entry.hex)
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.65))
        }
        .onTapGesture { colors.copyHex(entry.hex) }
        .help("Copy \(entry.hex)")
        .notchGlass(cornerRadius: 12, interactive: true, enabled: liquidGlassEnabled)
    }
}

private extension State where Value == Color {
    /// Binding for the native color well that also records the chosen
    /// color in the history when the picker commits (onChange settle).
    func wrappedValueBindingForColorPicker(colors: ColorHistoryManager) -> Binding<Color> {
        Binding(
            get: { wrappedValue },
            set: { newValue in
                wrappedValue = newValue
                colors.currentHex = newValue.hexString
            }
        )
    }
}
