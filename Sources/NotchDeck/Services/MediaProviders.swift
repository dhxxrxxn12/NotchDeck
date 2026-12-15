import AppKit
import Foundation
import NotchDeckCore

/// Minimal AppleScript runner mapping errors onto MediaError.
/// The first execute against a running player triggers the macOS
/// Automation (Apple Events) permission prompt — that is our lazy
/// permission request; a denial surfaces as AppleScript error -1743.
enum AppleScriptRunner {
    static func execute(_ source: String, app: MediaAppID) throws -> NSAppleEventDescriptor? {
        guard let script = NSAppleScript(source: source) else {
            throw MediaError.appleScriptFailed(app, "Could not compile script")
        }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error {
            let code = (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue ?? 0
            if code == -1743 { // errAEEventNotPermitted
                throw MediaError.permissionDenied(app)
            }
            let message = (error[NSAppleScript.errorMessage] as? String) ?? "AppleScript error \(code)"
            throw MediaError.appleScriptFailed(app, message)
        }
        return result
    }

    static func item(_ desc: NSAppleEventDescriptor?, _ index: Int) -> NSAppleEventDescriptor? {
        desc?.atIndex(index)
    }
}

/// Shared script templates for both players (their AppleScript dictionaries
/// use the same verbs for the operations we need).
private enum Script {
    static func app(_ bundleID: String) -> String { "application id \"\(bundleID)\"" }

    static func state(bundleID: String) -> String {
        """
        tell \(app(bundleID))
            if player state is stopped then return "STOPPED"
            set t to current track
            return {name of t, artist of t, album of t, duration of t, player position, (player state = playing), favorited of t}
        end tell
        """
    }

    static func position(bundleID: String) -> String {
        "tell \(app(bundleID)) to return player position"
    }

    static func control(bundleID: String, _ verb: String) -> String {
        "tell \(app(bundleID)) to \(verb)"
    }

    static func seek(bundleID: String, seconds: Double) -> String {
        "tell \(app(bundleID)) to set player position to \(String(format: "%.3f", seconds))"
    }
}

private func isAppRunning(_ bundleID: String) -> Bool {
    NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID }
}

/// Apple Music via AppleScript (`com.apple.Music`).
@MainActor
final class AppleMusicProvider: MediaProvider {
    private let bundleID = "com.apple.Music"
    var source: MediaAppID { .appleMusic }
    var displayName: String { "Apple Music" }
    var isRunning: Bool { isAppRunning(bundleID) }

    func fetchState() async throws -> TrackInfo? {
        guard isRunning else { throw MediaError.notRunning(.appleMusic) }
        let desc = try AppleScriptRunner.execute(Script.state(bundleID: bundleID), app: .appleMusic)
        if desc?.stringValue == "STOPPED" { return nil }
        guard let title = AppleScriptRunner.item(desc, 1)?.stringValue else { return nil }
        return TrackInfo(
            title: title,
            artist: AppleScriptRunner.item(desc, 2)?.stringValue ?? "Unknown Artist",
            album: AppleScriptRunner.item(desc, 3)?.stringValue,
            duration: AppleScriptRunner.item(desc, 4)?.doubleValue,
            position: AppleScriptRunner.item(desc, 5)?.doubleValue,
            isPlaying: AppleScriptRunner.item(desc, 6)?.booleanValue ?? false,
            source: .appleMusic,
            isFavorite: AppleScriptRunner.item(desc, 7)?.booleanValue ?? false
        )
    }

    func fetchLyrics() async -> String? {
        guard isRunning else { return nil }
        let src = "tell \(Script.app(bundleID)) to return lyrics of current track"
        let desc = try? AppleScriptRunner.execute(src, app: .appleMusic)
        return desc?.stringValue
    }

    func toggleFavorite() throws -> Bool {
        guard isRunning else { throw MediaError.notRunning(.appleMusic) }
        let src = """
        tell \(Script.app(bundleID))
            set favorited of current track to not (favorited of current track)
            return favorited of current track
        end tell
        """
        let desc = try AppleScriptRunner.execute(src, app: .appleMusic)
        return desc?.booleanValue ?? false
    }

    func fetchPosition() async throws -> TimeInterval? {
        guard isRunning else { throw MediaError.notRunning(.appleMusic) }
        let desc = try AppleScriptRunner.execute(Script.position(bundleID: bundleID), app: .appleMusic)
        return desc?.doubleValue
    }

    func fetchArtworkData(for track: TrackInfo) async -> Data? {
        guard isRunning else { return nil }
        let src = "tell \(Script.app(bundleID)) to return data of first artwork of current track"
        let desc = try? AppleScriptRunner.execute(src, app: .appleMusic)
        return desc?.data
    }

    func playPause() throws { try run(Script.control(bundleID: bundleID, "playpause")) }
    func nextTrack() throws { try run(Script.control(bundleID: bundleID, "next track")) }
    func previousTrack() throws { try run(Script.control(bundleID: bundleID, "previous track")) }
    func seek(to seconds: TimeInterval) throws { try run(Script.seek(bundleID: bundleID, seconds: seconds)) }

    private func run(_ source: String) throws {
        guard isRunning else { throw MediaError.notRunning(.appleMusic) }
        _ = try AppleScriptRunner.execute(source, app: .appleMusic)
    }
}

/// Spotify via AppleScript (`com.spotify.client`). Note the track
/// `duration`/`player position` properties return seconds as real numbers.
@MainActor
final class SpotifyProvider: MediaProvider {
    private let bundleID = "com.spotify.client"
    var source: MediaAppID { .spotify }
    var displayName: String { "Spotify" }
    var isRunning: Bool { isAppRunning(bundleID) }

    func fetchState() async throws -> TrackInfo? {
        guard isRunning else { throw MediaError.notRunning(.spotify) }
        let desc = try AppleScriptRunner.execute(Script.state(bundleID: bundleID), app: .spotify)
        if desc?.stringValue == "STOPPED" { return nil }
        guard let title = AppleScriptRunner.item(desc, 1)?.stringValue else { return nil }
        return TrackInfo(
            title: title,
            artist: AppleScriptRunner.item(desc, 2)?.stringValue ?? "Unknown Artist",
            album: AppleScriptRunner.item(desc, 3)?.stringValue,
            duration: AppleScriptRunner.item(desc, 4)?.doubleValue,
            position: AppleScriptRunner.item(desc, 5)?.doubleValue,
            isPlaying: AppleScriptRunner.item(desc, 6)?.booleanValue ?? false,
            source: .spotify
        )
    }

    func fetchPosition() async throws -> TimeInterval? {
        guard isRunning else { throw MediaError.notRunning(.spotify) }
        let desc = try AppleScriptRunner.execute(Script.position(bundleID: bundleID), app: .spotify)
        return desc?.doubleValue
    }

    func fetchArtworkData(for track: TrackInfo) async -> Data? {
        guard isRunning else { return nil }
        let src = "tell \(Script.app(bundleID)) to return artwork url of current track"
        guard let desc = try? AppleScriptRunner.execute(src, app: .spotify),
              let urlString = desc.stringValue,
              let url = URL(string: urlString) else { return nil }
        return try? await URLSession.shared.data(from: url).0
    }

    func playPause() throws { try run(Script.control(bundleID: bundleID, "playpause")) }
    func nextTrack() throws { try run(Script.control(bundleID: bundleID, "next track")) }
    func previousTrack() throws { try run(Script.control(bundleID: bundleID, "previous track")) }
    func seek(to seconds: TimeInterval) throws { try run(Script.seek(bundleID: bundleID, seconds: seconds)) }

    private func run(_ source: String) throws {
        guard isRunning else { throw MediaError.notRunning(.spotify) }
        _ = try AppleScriptRunner.execute(source, app: .spotify)
    }
}
