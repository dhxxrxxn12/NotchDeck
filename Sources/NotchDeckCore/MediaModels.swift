import Foundation

/// Which player a track came from.
public enum MediaAppID: String, Sendable, Equatable {
    case appleMusic = "Apple Music"
    case spotify = "Spotify"
}

/// Errors surfaced by media providers. `permissionDenied` is the
/// Automation (Apple Events) TCC denial (-1743) — handled with a friendly
/// inline message in Home, never by re-prompting in a loop.
public enum MediaError: Error, Equatable, Sendable {
    case notRunning(MediaAppID)
    case permissionDenied(MediaAppID)
    case noTrack(MediaAppID)
    case appleScriptFailed(MediaAppID, String)
}

/// A normalized now-playing snapshot, independent of source app.
public struct TrackInfo: Equatable, Sendable {
    public var title: String
    public var artist: String
    public var album: String?
    public var duration: TimeInterval?
    public var position: TimeInterval?
    public var isPlaying: Bool
    public var source: MediaAppID
    public var persistentID: String?
    /// Favorited/liked in the source app (Apple Music only today).
    public var isFavorite: Bool
    /// Artwork bytes carried by the notification payload, when present
    /// (lets artwork work even when Automation is denied).
    public var artworkData: Data?
    /// Artwork URL carried by the notification payload (Spotify).
    public var artworkURLString: String?

    public init(title: String,
                artist: String,
                album: String? = nil,
                duration: TimeInterval? = nil,
                position: TimeInterval? = nil,
                isPlaying: Bool = false,
                source: MediaAppID,
                persistentID: String? = nil,
                isFavorite: Bool = false,
                artworkData: Data? = nil,
                artworkURLString: String? = nil) {
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.position = position
        self.isPlaying = isPlaying
        self.source = source
        self.persistentID = persistentID
        self.isFavorite = isFavorite
        self.artworkData = artworkData
        self.artworkURLString = artworkURLString
    }

    /// Identity used for artwork caching / change detection.
    public var identityKey: String {
        if let persistentID, !persistentID.isEmpty { return "\(source.rawValue)|\(persistentID)" }
        return "\(source.rawValue)|\(title)|\(artist)"
    }

    public func withPosition(_ newPosition: TimeInterval) -> TrackInfo {
        var copy = self
        copy.position = newPosition
        return copy
    }

    public func withPlaying(_ playing: Bool) -> TrackInfo {
        var copy = self
        copy.isPlaying = playing
        return copy
    }
}

/// A player backend (Apple Music / Spotify). Implementations in the app
/// target drive the player via AppleScript; state also arrives via
/// distributed notifications which the manager parses with the pure
/// parsers below. The private MediaRemote framework is intentionally
/// NOT used (restricted on recent macOS).
@MainActor
public protocol MediaProvider: AnyObject {
    var source: MediaAppID { get }
    var displayName: String { get }
    var isRunning: Bool { get }

    /// Full state fetch (title/artist/album/duration/position/playing).
    /// Triggers the Automation permission prompt on first use when the
    /// player is running — callers must handle `permissionDenied`.
    func fetchState() async throws -> TrackInfo?
    /// Cheap position-only fetch for polling.
    func fetchPosition() async throws -> TimeInterval?
    /// Artwork image data (PNG/TIFF/JPEG), if the player exposes any.
    func fetchArtworkData(for track: TrackInfo) async -> Data?

    func playPause() throws
    func nextTrack() throws
    func previousTrack() throws
    func seek(to seconds: TimeInterval) throws

    /// Plain-text lyrics for the current track, if the player exposes any.
    func fetchLyrics() async -> String?
    /// Toggle the current track's favorite/liked state; returns its new value.
    func toggleFavorite() throws -> Bool
}

extension MediaProvider {
    public func fetchLyrics() async -> String? { nil }
    public func toggleFavorite() throws -> Bool { false }
}

// MARK: - Distributed-notification parsing (pure, unit-tested)

private func stringValue(_ info: [AnyHashable: Any], _ keys: [String]) -> String? {
    for key in keys {
        if let v = info[key] as? String, !v.isEmpty { return v }
        if let v = info[key] as? NSString, v.length > 0 { return v as String }
    }
    return nil
}

private func doubleValue(_ info: [AnyHashable: Any], _ keys: [String]) -> Double? {
    for key in keys {
        if let v = info[key] as? NSNumber { return v.doubleValue }
        if let v = info[key] as? Double { return v }
        if let v = info[key] as? Int { return Double(v) }
    }
    return nil
}

private func boolValue(_ info: [AnyHashable: Any], _ keys: [String]) -> Bool? {
    for key in keys {
        if let v = info[key] as? Bool { return v }
        if let v = info[key] as? NSNumber { return v.boolValue }
    }
    return nil
}

private func isPlayingValue(_ info: [AnyHashable: Any]) -> Bool {
    if let state = stringValue(info, ["Player State", "playerState", "State", "state", "playbackState", "Playback State"]) {
        return state.localizedCaseInsensitiveCompare("Playing") == .orderedSame
    }
    if let b = boolValue(info, ["Is Playing", "isPlaying", "Playing"]) { return b }
    if let n = doubleValue(info, ["Player State", "playerState"]) { return n != 0 }
    return false
}

/// Artwork carried inside a notification payload, when present:
/// raw image data (Music) or a URL string (Spotify).
private func artworkFields(_ info: [AnyHashable: Any]) -> (data: Data?, urlString: String?) {
    var data: Data?
    for key in ["Artwork Data", "Artwork", "artworkData", "Album Artwork", "artwork"] {
        if let d = info[key] as? Data { data = d; break }
    }
    var urlString: String?
    for key in ["Artwork URL", "Artwork Url", "artworkURL", "Album Artwork URL", "artworkUrl"] {
        if let s = stringValue(info, [key]) { urlString = s; break }
    }
    return (data, urlString)
}

private func isStopped(_ info: [AnyHashable: Any]) -> Bool {
    guard let state = stringValue(info, ["Player State", "playerState", "State"]) else { return false }
    return state.localizedCaseInsensitiveCompare("Stopped") == .orderedSame
}

/// Parser for `com.spotify.client.PlaybackStateChanged`.
/// Known keys include "Track Name", "Artist", "Album", "Track ID",
/// "Duration (ms)" and "Player State" ("Playing"/"Paused"/"Stopped").
public enum SpotifyNotificationParser {
    /// True when the payload says the player stopped (vs. malformed data).
    public static func isStoppedMarker(_ userInfo: [AnyHashable: Any]) -> Bool {
        isStopped(userInfo)
    }

    public static func parse(_ userInfo: [AnyHashable: Any]) -> TrackInfo? {
        if isStopped(userInfo) { return nil }
        guard let title = stringValue(userInfo, ["Track Name", "Name", "Title"]) else { return nil }
        var duration: TimeInterval?
        if let ms = doubleValue(userInfo, ["Duration (ms)", "Duration MS", "durationMs"]) {
            duration = ms / 1000.0
        } else if let d = doubleValue(userInfo, ["Duration"]) {
            duration = d > 10_000 ? d / 1000.0 : d
        }
        var position: TimeInterval?
        if let ms = doubleValue(userInfo, ["Position (ms)"]) {
            position = ms / 1000.0
        } else if let p = doubleValue(userInfo, ["Position"]) {
            position = p
        }
        return TrackInfo(
            title: title,
            artist: stringValue(userInfo, ["Artist"]) ?? "Unknown Artist",
            album: stringValue(userInfo, ["Album"]),
            duration: duration,
            position: position,
            isPlaying: isPlayingValue(userInfo),
            source: .spotify,
            persistentID: stringValue(userInfo, ["Track ID", "Track Id", "id"]),
            artworkData: artworkFields(userInfo).data,
            artworkURLString: artworkFields(userInfo).urlString
        )
    }
}

/// Parser for `com.apple.Music.playerInfo`.
/// Known keys include "Name", "Artist", "Album", "Persistent ID",
/// "Total Time" (milliseconds), "Position" (seconds) and "Player State".
public enum AppleMusicNotificationParser {
    public static func isStoppedMarker(_ userInfo: [AnyHashable: Any]) -> Bool {
        isStopped(userInfo)
    }

    public static func parse(_ userInfo: [AnyHashable: Any]) -> TrackInfo? {
        if isStopped(userInfo) { return nil }
        guard let title = stringValue(userInfo, ["Name", "Title", "Track Name"]) else { return nil }
        var duration: TimeInterval?
        if let ms = doubleValue(userInfo, ["Total Time", "Duration (ms)"]) {
            duration = ms / 1000.0
        } else if let d = doubleValue(userInfo, ["Duration"]) {
            duration = d > 10_000 ? d / 1000.0 : d
        }
        let position = doubleValue(userInfo, ["Position", "Elapsed Time", "Position (s)"])
        return TrackInfo(
            title: title,
            artist: stringValue(userInfo, ["Artist"]) ?? "Unknown Artist",
            album: stringValue(userInfo, ["Album"]),
            duration: duration,
            position: position,
            isPlaying: isPlayingValue(userInfo),
            source: .appleMusic,
            persistentID: stringValue(userInfo, ["Persistent ID", "Persistent Id", "id"]),
            artworkData: artworkFields(userInfo).data,
            artworkURLString: artworkFields(userInfo).urlString
        )
    }
}
