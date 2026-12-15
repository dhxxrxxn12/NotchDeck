import Foundation

/// Pure page-index math for swipeable pages (dots must stay in sync with
/// the tab bar, which drives the same `selectedTab`).
public enum PageSync {
    /// Next/previous index with clamping (no wraparound).
    public static func advanced(from index: Int, by delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(count - 1, max(0, index + delta))
    }

    public static func next(from index: Int, count: Int) -> Int {
        advanced(from: index, by: 1, count: count)
    }

    public static func previous(from index: Int, count: Int) -> Int {
        advanced(from: index, by: -1, count: count)
    }

    /// Map a tab to its page index (order = Phase1Tab.allCases order).
    public static func index(of tab: Phase1Tab) -> Int {
        Phase1Tab.allCases.firstIndex(of: tab) ?? 0
    }

    public static func tab(at index: Int) -> Phase1Tab {
        let clamped = advanced(from: index, by: 0, count: Phase1Tab.allCases.count)
        return Phase1Tab.allCases[clamped]
    }
}

/// Pure seek math for the player scrubber.
public enum SeekMath {
    /// Clamp a seek target into [0, duration] (duration <= 0 means unknown:
    /// only the lower bound applies).
    public static func clampedPosition(_ value: Double, duration: Double) -> Double {
        if duration > 0 {
            return min(max(0, value), duration)
        }
        return max(0, value)
    }

    /// Seconds remaining (never negative).
    public static func remaining(position: Double, duration: Double) -> Double {
        max(0, duration - position)
    }

    /// Playback fraction 0...1 for progress rendering.
    public static func fraction(position: Double, duration: Double) -> Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, position / duration))
    }
}

/// Local favorites for players with no native like API (Spotify):
/// a persisted set of track identity keys. Apple Music uses its native
/// `favorited` property instead — see MediaManager.toggleFavorite.
public final class FavoritesStore {
    private let defaults: UserDefaults
    private let key = "notchdeck.favorites.local"

    public private(set) var favoriteIDs: Set<String>

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let saved = defaults.stringArray(forKey: key) {
            favoriteIDs = Set(saved)
        } else {
            favoriteIDs = []
        }
    }

    public func isFavorite(_ trackID: String) -> Bool {
        favoriteIDs.contains(trackID)
    }

    /// Toggles and returns the new state.
    @discardableResult
    public func toggle(_ trackID: String) -> Bool {
        if favoriteIDs.contains(trackID) {
            favoriteIDs.remove(trackID)
            persist()
            return false
        }
        favoriteIDs.insert(trackID)
        persist()
        return true
    }

    private func persist() {
        defaults.set(Array(favoriteIDs), forKey: key)
    }
}
