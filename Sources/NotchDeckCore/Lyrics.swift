import Foundation

/// Lyrics lines for a track, parsed from the plain-text lyrics string
/// Apple Music exposes via AppleScript (`lyrics of current track`).
/// AppleScript gives no per-line timestamps, so the "current line" is
/// estimated proportionally (elapsed / duration × line count) — good
/// enough for a karaoke-style display, and exact at the boundaries.
public struct LyricsTrack: Equatable, Sendable {
    public var lines: [String]

    public init(lines: [String]) {
        self.lines = lines
    }

    public var isEmpty: Bool { lines.isEmpty }

    /// Current line index for a playback position (proportional estimate).
    public func currentIndex(at position: TimeInterval, duration: TimeInterval) -> Int? {
        guard !lines.isEmpty else { return nil }
        guard duration > 0 else { return 0 }
        let fraction = min(1, max(0, position / duration))
        return min(lines.count - 1, Int(fraction * Double(lines.count)))
    }

    /// (current, next) lines at a playback position.
    public func currentAndNext(at position: TimeInterval, duration: TimeInterval) -> (current: String?, next: String?) {
        guard let idx = currentIndex(at: position, duration: duration) else { return (nil, nil) }
        let next = idx + 1 < lines.count ? lines[idx + 1] : nil
        return (lines[idx], next)
    }
}

public enum LyricsParser {
    /// Splits a raw lyrics blob into trimmed, non-empty lines.
    public static func parse(_ raw: String?) -> LyricsTrack {
        guard let raw else { return LyricsTrack(lines: []) }
        let lines = raw
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return LyricsTrack(lines: lines)
    }
}
