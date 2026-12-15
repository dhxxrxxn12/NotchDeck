import XCTest
@testable import NotchDeckCore

final class MediaParsingTests: XCTestCase {
    // MARK: Spotify

    func testSpotifyParsePlaying() {
        let info: [AnyHashable: Any] = [
            "Track Name": "Midnight Drive",
            "Artist": "Synthwave Club",
            "Album": "Neon Roads",
            "Track ID": "spotify:track:abc123",
            "Duration (ms)": NSNumber(value: 194_000),
            "Player State": "Playing",
        ]
        let track = SpotifyNotificationParser.parse(info)
        XCTAssertEqual(track?.title, "Midnight Drive")
        XCTAssertEqual(track?.artist, "Synthwave Club")
        XCTAssertEqual(track?.album, "Neon Roads")
        XCTAssertEqual(track?.duration ?? 0, 194, accuracy: 0.001)
        XCTAssertEqual(track?.isPlaying, true)
        XCTAssertEqual(track?.source, .spotify)
        XCTAssertEqual(track?.persistentID, "spotify:track:abc123")
    }

    func testSpotifyParsePausedAndStopped() {
        let paused: [AnyHashable: Any] = [
            "Track Name": "Lo-Fi Morning",
            "Artist": "Chill Beats",
            "Player State": "Paused",
        ]
        XCTAssertEqual(SpotifyNotificationParser.parse(paused)?.isPlaying, false)

        let stopped: [AnyHashable: Any] = ["Player State": "Stopped"]
        XCTAssertNil(SpotifyNotificationParser.parse(stopped))
        XCTAssertTrue(SpotifyNotificationParser.isStoppedMarker(stopped))
    }

    func testSpotifyMissingTitleReturnsNil() {
        XCTAssertNil(SpotifyNotificationParser.parse(["Artist": "Someone"]))
    }

    // MARK: Apple Music

    func testAppleMusicParse() {
        let info: [AnyHashable: Any] = [
            "Name": "Hunnids",
            "Artist": "Demo Artist",
            "Album": "Demo Album",
            "Persistent ID": "12345",
            "Total Time": NSNumber(value: 166_000),
            "Position": NSNumber(value: 42.5),
            "Player State": "Playing",
        ]
        let track = AppleMusicNotificationParser.parse(info)
        XCTAssertEqual(track?.title, "Hunnids")
        XCTAssertEqual(track?.duration ?? 0, 166, accuracy: 0.001)
        XCTAssertEqual(track?.position ?? 0, 42.5, accuracy: 0.001)
        XCTAssertEqual(track?.isPlaying, true)
        XCTAssertEqual(track?.source, .appleMusic)
    }

    func testAppleMusicAlternateKeys() {
        let info: [AnyHashable: Any] = [
            "Title": "Alt Keys",
            "Artist": "Someone",
            "Is Playing": NSNumber(value: true),
        ]
        let track = AppleMusicNotificationParser.parse(info)
        XCTAssertEqual(track?.title, "Alt Keys")
        XCTAssertEqual(track?.artist, "Someone")
        XCTAssertEqual(track?.isPlaying, true) // via Is Playing bool fallback
    }

    // MARK: TrackInfo helpers

    func testWithPositionAndIdentity() {
        var track = TrackInfo(title: "T", artist: "A", duration: 100, position: 10, source: .spotify, persistentID: "id1")
        track = track.withPosition(55)
        XCTAssertEqual(track.position ?? 0, 55, accuracy: 0.001)
        XCTAssertEqual(track.identityKey, "Spotify|id1")

        let noID = TrackInfo(title: "T", artist: "A", source: .appleMusic)
        XCTAssertEqual(noID.identityKey, "Apple Music|T|A")
    }
}
