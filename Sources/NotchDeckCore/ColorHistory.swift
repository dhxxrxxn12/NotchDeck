import Foundation

/// One recently picked color (hex + when it was picked).
public struct RecentColor: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var hex: String // "#RRGGBB" (uppercase)
    public var dateAdded: Date

    public init(id: UUID = UUID(), hex: String, dateAdded: Date = Date()) {
        self.id = id
        self.hex = hex
        self.dateAdded = dateAdded
    }
}

/// Pure recent-colors list logic: dedupe (move-to-front), cap at 20.
public enum ColorHistoryLogic {
    public static let maxColors = 20

    public static func normalized(_ hex: String) -> String {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !s.hasPrefix("#") { s = "#" + s }
        return s
    }

    /// Adds (or bumps) a color to the front, keeping at most `maxColors`.
    public static func adding(_ hex: String, to list: [RecentColor], date: Date = Date()) -> [RecentColor] {
        let normalized = normalized(hex)
        var result = list.filter { $0.hex != normalized }
        result.insert(RecentColor(hex: normalized, dateAdded: date), at: 0)
        return Array(result.prefix(maxColors))
    }

    public static func removing(id: UUID, from list: [RecentColor]) -> [RecentColor] {
        list.filter { $0.id != id }
    }
}
