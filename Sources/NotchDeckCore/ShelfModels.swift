import Foundation

public enum ShelfItemKind: String, Codable, Sendable {
    case file
    case folder
    case image
    case text
    case url
}

/// One shelf entry. Files that already exist on disk are kept by reference
/// (security-scoped bookmark data); promised/in-memory items are copied
/// into Application Support and referenced by `storedRelativePath`.
/// Text snippets and links are virtual (no file at all).
public struct ShelfItem: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var kind: ShelfItemKind
    public var displayName: String
    /// Security-scoped bookmark for reference files.
    public var bookmarkData: Data?
    /// Fallback absolute path for reference files (when bookmarking fails
    /// or for dedup/display). Not used for copied items.
    public var sourcePath: String?
    /// Path relative to ~/Library/Application Support/NotchDeck/Shelf/
    /// for copied items.
    public var storedRelativePath: String?
    /// Text snippet content (kind == .text).
    public var text: String?
    /// Link target (kind == .url).
    public var urlString: String?
    /// Size in bytes (copied items count toward the storage cap).
    public var byteSize: Int64
    public var dateAdded: Date
    /// Stable de-duplication key (path / URL / text hash), set at add time.
    public var dedupKey: String

    public init(id: UUID = UUID(),
                kind: ShelfItemKind,
                displayName: String,
                bookmarkData: Data? = nil,
                sourcePath: String? = nil,
                storedRelativePath: String? = nil,
                text: String? = nil,
                urlString: String? = nil,
                byteSize: Int64 = 0,
                dateAdded: Date = Date(),
                dedupKey: String) {
        self.id = id
        self.kind = kind
        self.displayName = displayName
        self.bookmarkData = bookmarkData
        self.sourcePath = sourcePath
        self.storedRelativePath = storedRelativePath
        self.text = text
        self.urlString = urlString
        self.byteSize = byteSize
        self.dateAdded = dateAdded
        self.dedupKey = dedupKey
    }

    /// True when this item's bytes live in app storage and count toward the cap.
    public var isCopied: Bool { storedRelativePath != nil }

    /// Virtual items (text/links) have no file to go missing.
    public var isVirtual: Bool { kind == .text || kind == .url }
}

/// Pure shelf-index logic: de-duplication, storage-cap accounting, and
/// age-based pruning. File/bookmark resolution lives in the app target.
public enum ShelfLogic {
    /// FNV-1a 64-bit hash as hex — stable across launches (unlike String.hashValue).
    public static func stableHash(_ s: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in s.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }

    public static func dedupKey(path: String) -> String {
        "path:" + (path as NSString).standardizingPath
    }

    public static func dedupKey(urlString: String) -> String {
        "url:" + urlString
    }

    public static func dedupKey(text: String) -> String {
        "text:" + stableHash(text)
    }

    /// Items from `candidates` whose dedupKey is not already present.
    public static func filterDuplicates(_ candidates: [ShelfItem], existing: [ShelfItem]) -> [ShelfItem] {
        var seen = Set(existing.map(\.dedupKey))
        return candidates.filter { item in
            if seen.contains(item.dedupKey) { return false }
            seen.insert(item.dedupKey)
            return true
        }
    }

    /// Total bytes of copied items (references don't count).
    public static func copiedBytes(_ items: [ShelfItem]) -> Int64 {
        items.reduce(0) { $0 + ($1.isCopied ? $1.byteSize : 0) }
    }

    /// True when accepting `incomingBytes` of copied data would exceed the cap.
    public static func exceedsCap(incomingBytes: Int64, existing: [ShelfItem], capBytes: Int64) -> Bool {
        copiedBytes(existing) + incomingBytes > capBytes
    }

    /// Items added before `now - days` (for auto-clear). `days <= 0` disables.
    public static func itemsOlderThan(days: Int, now: Date, items: [ShelfItem]) -> [ShelfItem] {
        guard days > 0 else { return [] }
        let cutoff = now.addingTimeInterval(-Double(days) * 86400)
        return items.filter { $0.dateAdded < cutoff }
    }

    /// Availability given whether a location resolved successfully.
    /// Virtual items are always available; file items with no resolved
    /// URL are "missing" (stale bookmark / deleted original).
    public enum Availability: Equatable {
        case available
        case missing
    }

    public static func availability(for item: ShelfItem, hasResolvedURL: Bool) -> Availability {
        if item.isVirtual { return .available }
        return hasResolvedURL ? .available : .missing
    }
}
