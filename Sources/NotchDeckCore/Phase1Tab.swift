import Foundation

/// Expanded-panel tabs. Phase 1 ships placeholder content for each;
/// later phases fill them in (Home → Timer → Shelf → Stats → Calendar
/// → Color Picker → Clipboard → Settings).
public enum Phase1Tab: String, CaseIterable, Identifiable, Sendable {
    case home = "Home"
    case shelf = "Shelf"
    case timer = "Timer"
    case stats = "Stats"
    case calendar = "Calendar"
    case colorPicker = "Color"
    case clipboard = "Clipboard"

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .home: return "house.fill"
        case .shelf: return "tray.full.fill"
        case .timer: return "timer"
        case .stats: return "cpu"
        case .calendar: return "calendar"
        case .colorPicker: return "eyedropper"
        case .clipboard: return "doc.on.clipboard"
        }
    }

    public var placeholderText: String {
        switch self {
        case .home: return "Now Playing arrives in the Home phase"
        case .shelf: return "File shelf arrives in the Shelf phase"
        case .timer: return "Timer arrives in the Timer phase"
        case .stats: return "System stats arrive in the Stats phase"
        case .calendar: return "Calendar arrives in the Calendar phase"
        case .colorPicker: return "Color picker arrives soon"
        case .clipboard: return "Clipboard history arrives soon"
        }
    }
}
