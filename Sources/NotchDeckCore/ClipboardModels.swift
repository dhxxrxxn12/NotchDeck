import Foundation

public enum ClipboardKind: String, Codable, Sendable {
    case text
    case image
    case url
}

/// One clipboard-history entry. Image bytes live in a file under
/// Application Support (referenced by `imageFilename`); the index itself
/// is JSON, so restoration is cheap.
public struct ClipboardEntry: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var kind: ClipboardKind
    public var text: String?
    public var urlString: String?
    public var imageFilename: String?
    public var dateAdded: Date
    public var isPinned: Bool

    public init(id: UUID = UUID(),
                kind: ClipboardKind,
                text: String? = nil,
                urlString: String? = nil,
                imageFilename: String? = nil,
                dateAdded: Date = Date(),
                isPinned: Bool = false) {
        self.id = id
        self.kind = kind
        self.text = text
        self.urlString = urlString
        self.imageFilename = imageFilename
        self.dateAdded = dateAdded
        self.isPinned = isPinned
    }

    /// Display title for list rows.
    public var displayTitle: String {
        switch kind {
        case .text: return String((text ?? "").prefix(60))
        case .url: return urlString ?? "Link"
        case .image: return "Image"
        }
    }
}

/// Pure clipboard-history rules (tested): concealed/transient exclusion,
/// de-duplication, and the 30-item cap that always keeps pinned entries.
public enum ClipboardLogic {
    public static let maxEntries = 30

    /// Pasteboard types that mark content as transient/concealed
    /// (password managers, 1Password, etc.) — such items are never stored.
    public static let excludedTypes: Set<String> = [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
        "com.apple.nspasteboard.ConcealedType",
    ]

    public static func shouldSkip(types: [String]) -> Bool {
        !Set(types).isDisjoint(with: excludedTypes)
    }

    /// Stable identity for de-duplication.
    public static func dedupKey(for entry: ClipboardEntry) -> String {
        switch entry.kind {
        case .text: return "text:" + ShelfLogic.stableHash(entry.text ?? "")
        case .url: return "url:" + (entry.urlString ?? "")
        case .image: return "image:" + (entry.imageFilename ?? "\(entry.id)")
        }
    }

    /// Inserts at front (newest first), drops exact duplicates of the
    /// newest, and enforces the cap while preserving pinned entries.
    public static func inserting(_ entry: ClipboardEntry, into list: [ClipboardEntry]) -> [ClipboardEntry] {
        let key = dedupKey(for: entry)
        var result = list.filter { dedupKey(for: $0) != key }
        result.insert(entry, at: 0)
        while result.count > maxEntries {
            // Remove the oldest unpinned entry.
            guard let idx = result.lastIndex(where: { !$0.isPinned }) else { break }
            result.remove(at: idx)
        }
        return result
    }
}
