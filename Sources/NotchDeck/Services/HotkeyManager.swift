import AppKit
import Carbon
import Foundation
import Observation

/// Global toggle hotkey via Carbon's RegisterEventHotKey (no third-party
/// package needed). Default: ⌘⌥N. Recordable from Settings → Shortcuts.
@MainActor
@Observable
final class HotkeyManager {
    private(set) var keyCode: UInt32 = 45 { // kVK_ANSI_N
        didSet { UserDefaults.standard.set(Int(keyCode), forKey: Keys.keyCode) }
    }
    private(set) var modifierMask: UInt32 = 256 + 2048 { // cmdKey | optionKey
        didSet { UserDefaults.standard.set(Int(modifierMask), forKey: Keys.modifiers) }
    }

    var onToggle: (() -> Void)?

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var captureMonitor: Any?
    private var captureHandler: ((UInt32, UInt32) -> Void)?

    private enum Keys {
        static let keyCode = "notchdeck.hotkey.keyCode"
        static let modifiers = "notchdeck.hotkey.modifiers"
    }

    init() {
        let d = UserDefaults.standard
        if d.object(forKey: Keys.keyCode) != nil { keyCode = UInt32(d.integer(forKey: Keys.keyCode)) }
        if d.object(forKey: Keys.modifiers) != nil { modifierMask = UInt32(d.integer(forKey: Keys.modifiers)) }
        register()
    }

    func tearDown() {
        cancelCapture()
        unregister()
    }

    var displayShortcut: String {
        var prefix = ""
        if modifierMask & 4096 != 0 { prefix += "⌃" } // controlKey
        if modifierMask & 2048 != 0 { prefix += "⌥" } // optionKey
        if modifierMask & 512 != 0 { prefix += "⇧" } // shiftKey
        if modifierMask & 256 != 0 { prefix += "⌘" } // cmdKey
        return prefix + Self.keyName(for: keyCode)
    }

    func apply(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifierMask = modifiers
        register()
    }

    // MARK: - Registration

    private func register() {
        unregister()
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { nextHandler, event, userData in
                guard let userData else { return OSStatus(noErr) }
                let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { manager.onToggle?() }
                }
                return OSStatus(noErr)
            },
            1, &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandlerRef
        )
        guard status == noErr else { return }
        var hotKeyID = EventHotKeyID(signature: OSType(0x4E44434B) /* 'NDCK' */, id: 1)
        var ref: EventHotKeyRef?
        let regStatus = RegisterEventHotKey(keyCode, modifierMask, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        if regStatus == noErr { hotKeyRef = ref }
    }

    private func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    // MARK: - Capture (Settings "Record" flow)

    func beginCapture(onCaptured: @escaping (UInt32, UInt32) -> Void) {
        cancelCapture()
        captureHandler = onCaptured
        captureMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 { // Esc cancels
                self.cancelCapture()
                return nil
            }
            let mask = Self.carbonMask(from: event.modifierFlags)
            let kc = UInt32(event.keyCode)
            let handler = self.captureHandler
            self.cancelCapture()
            handler?(kc, mask)
            return nil
        }
    }

    func cancelCapture() {
        if let captureMonitor {
            NSEvent.removeMonitor(captureMonitor)
            self.captureMonitor = nil
        }
        captureHandler = nil
    }

    private static func carbonMask(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var mask: UInt32 = 0
        if flags.contains(.command) { mask |= 256 } // cmdKey
        if flags.contains(.option) { mask |= 2048 } // optionKey
        if flags.contains(.control) { mask |= 4096 } // controlKey
        if flags.contains(.shift) { mask |= 512 } // shiftKey
        return mask
    }

    static func keyName(for keyCode: UInt32) -> String {
        let names: [UInt32: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
            11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2",
            20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8",
            29: "0", 31: "O", 32: "U", 34: "I", 35: "P", 37: "L", 38: "J", 40: "K", 41: ";",
            43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 49: "Space", 50: "`", 51: "⌫",
            53: "Esc", 36: "↩", 48: "⇥",
        ]
        return names[keyCode] ?? "Key \(keyCode)"
    }
}
