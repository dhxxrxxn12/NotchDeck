import NotchDeckCore
import SwiftUI

/// Timer tab: H/M/S steppers, Start/Pause/Resume + Reset, live progress,
/// and a presets list (add / edit / delete / reorder, persisted by
/// TimerManager in UserDefaults).
struct TimerView: View {
    @Bindable var timer: TimerManager
    var liquidGlassEnabled: Bool = true

    // Manual State backing (no @State macro — see README "CLT build note").
    private var _editingID: State<UUID?>
    private var _isCreating: State<Bool>
    private var _editName: State<String>
    private var _editMinutes: State<Int>
    private var _editColor: State<Color>

    init(timer: TimerManager, liquidGlassEnabled: Bool = true) {
        self.timer = timer
        self.liquidGlassEnabled = liquidGlassEnabled
        _editingID = State(initialValue: nil)
        _isCreating = State(initialValue: false)
        _editName = State(initialValue: "")
        _editMinutes = State(initialValue: 25)
        _editColor = State(initialValue: Color.orange)
    }

    var body: some View {
        let _ = timer.tickRevision // redraw countdown/progress on tick
        return HStack(alignment: .top, spacing: 16) {
            controlsSection
                .frame(width: 292)
            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(width: 1)
            presetsSection
                .frame(maxWidth: .infinity)
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Controls

    private var controlsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                stepperUnit(title: "Hours", value: $timer.hours, range: 0...99)
                colon
                stepperUnit(title: "Minutes", value: $timer.minutes, range: 0...59)
                colon
                stepperUnit(title: "Seconds", value: $timer.seconds, range: 0...59)
            }
            .opacity(timer.state == .running ? 0.45 : 1)
            .allowsHitTesting(timer.state != .running)

            if timer.state == .running || timer.state == .paused || timer.state == .finished {
                VStack(alignment: .leading, spacing: 4) {
                    Text(TimerManager.formatClock(timer.remaining))
                        .font(.system(size: 26, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                    ProgressView(value: timer.progress)
                        .tint(timer.state == .finished ? .green : .orange)
                    Text(timer.state == .finished ? "Finished — press Start to run again"
                         : timer.state == .paused ? "Paused" : "Running")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.white.opacity(0.55))
                }
            }

            HStack(spacing: 10) {
                primaryButton
                    .disabled(!timer.canStart && timer.state != .running)
                    .opacity((!timer.canStart && timer.state != .running) ? 0.45 : 1)

                Button("Reset") { timer.reset() }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.14)))
            }
        }
    }

    @ViewBuilder
    private var primaryButton: some View {
        if liquidGlassEnabled, #available(macOS 26, *) {
            Button(action: primaryAction) {
                Text(primaryTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity)
            }
            .notchPrimaryButtonStyle(enabled: liquidGlassEnabled,
                                     tint: timer.state == .running ? .orange : .green)
        } else {
            Button(action: primaryAction) {
                Text(primaryTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .foregroundStyle(timer.state == .running ? Color.black : Color.white)
            .background(RoundedRectangle(cornerRadius: 10).fill(primaryColor))
        }
    }

    private var primaryTitle: String {
        switch timer.state {
        case .running: return "Pause"
        case .paused: return "Resume"
        case .idle, .finished: return "Start"
        }
    }

    private var primaryColor: Color {
        timer.state == .running ? Color.orange : Color.green
    }

    private func primaryAction() {
        if timer.state == .running { timer.pause() } else { timer.start() }
    }

    private var colon: some View {
        Text(":")
            .font(.system(size: 24, weight: .light, design: .monospaced))
            .foregroundStyle(Color.white.opacity(0.5))
            .padding(.top, 2)
    }

    private func stepperUnit(title: String, value: Binding<Int>, range: ClosedRange<Int>) -> some View {
        VStack(spacing: 2) {
            Text("\(value.wrappedValue)")
                .font(.system(size: 27, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
                .frame(minWidth: 52)
            Stepper("", value: value, in: range)
                .labelsHidden()
                .controlSize(.small)
            Text(title)
                .font(.system(size: 9.5))
                .foregroundStyle(Color.white.opacity(0.55))
        }
    }

    // MARK: - Presets

    private var presetsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("PRESETS")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.55))
                Spacer()
                Button {
                    beginCreate()
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.plain)
                .help("Add preset")
            }

            List {
                ForEach(Array(timer.presets.enumerated()), id: \.element.id) { index, preset in
                    presetRow(preset, index: index, count: timer.presets.count)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 2, leading: 4, bottom: 2, trailing: 4))
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 54, maxHeight: 92)

            if _editingID.wrappedValue != nil || _isCreating.wrappedValue {
                editForm
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func presetRow(_ preset: TimerPreset, index: Int, count: Int) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Color(hex: preset.colorHex))
                .frame(width: 9, height: 9)
            Button {
                timer.loadPreset(preset)
            } label: {
                HStack(spacing: 6) {
                    Text(preset.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer()
                    Text(preset.durationLabel)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.55))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { beginEdit(preset) } label: {
                Image(systemName: "pencil").font(.system(size: 10))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.white.opacity(0.6))
            .help("Edit preset")
            Button { timer.movePreset(from: IndexSet(integer: index), to: index) } label: {
                Image(systemName: "chevron.up").font(.system(size: 9))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.white.opacity(0.6))
            .disabled(index == 0)
            .help("Move up")
            Button { timer.movePreset(from: IndexSet(integer: index), to: index + 2) } label: {
                Image(systemName: "chevron.down").font(.system(size: 9))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.white.opacity(0.6))
            .disabled(index >= count - 1)
            .help("Move down")
            Button { timer.deletePreset(id: preset.id) } label: {
                Image(systemName: "trash").font(.system(size: 10))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.white.opacity(0.6))
            .help("Delete preset")
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .notchGlass(cornerRadius: 9, interactive: true, enabled: liquidGlassEnabled)
    }

    private var editForm: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("Preset name", text: _editName.wrappedValueBinding)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(width: 110)
                Stepper("\(_editMinutes.wrappedValue) min", value: _editMinutes.wrappedValueBinding, in: 1...600)
                    .controlSize(.small)
                ColorPicker("", selection: _editColor.wrappedValueBinding)
                    .labelsHidden()
                    .controlSize(.small)
            }
            HStack(spacing: 8) {
                Button("Save") { saveEdit() }
                    .controlSize(.small)
                    .disabled(_editName.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Cancel") { cancelEdit() }
                    .controlSize(.small)
            }
        }
        .padding(8)
        .notchGlass(cornerRadius: 10, enabled: liquidGlassEnabled)
    }

    // MARK: - Edit state helpers

    private func beginCreate() {
        _editingID.wrappedValue = nil
        _isCreating.wrappedValue = true
        _editName.wrappedValue = "New Preset"
        _editMinutes.wrappedValue = 20
        _editColor.wrappedValue = .blue
    }

    private func beginEdit(_ preset: TimerPreset) {
        _isCreating.wrappedValue = false
        _editingID.wrappedValue = preset.id
        _editName.wrappedValue = preset.name
        _editMinutes.wrappedValue = max(1, preset.durationSeconds / 60)
        _editColor.wrappedValue = Color(hex: preset.colorHex)
    }

    private func saveEdit() {
        let name = _editName.wrappedValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let seconds = _editMinutes.wrappedValue * 60
        let hex = _editColor.wrappedValue.hexString
        if _isCreating.wrappedValue {
            timer.addPreset(name: name, durationSeconds: seconds, colorHex: hex)
        } else if let id = _editingID.wrappedValue {
            timer.updatePreset(id: id, name: name, durationSeconds: seconds, colorHex: hex)
        }
        cancelEdit()
    }

    private func cancelEdit() {
        _editingID.wrappedValue = nil
        _isCreating.wrappedValue = false
    }
}

// MARK: - Manual State bindings (CLT workaround, as in AudioBarsView)

extension State {
    var wrappedValueBinding: Binding<Value> {
        Binding(get: { wrappedValue }, set: { wrappedValue = $0 })
    }
}

// MARK: - Color hex conversion

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        var value: UInt64 = 0
        Scanner(string: s).scanHexInt64(&value)
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }

    var hexString: String {
        guard let rgb = NSColor(self).usingColorSpace(.deviceRGB) else { return "#000000" }
        return String(format: "#%02X%02X%02X",
                      Int((rgb.redComponent * 255).rounded()),
                      Int((rgb.greenComponent * 255).rounded()),
                      Int((rgb.blueComponent * 255).rounded()))
    }
}
