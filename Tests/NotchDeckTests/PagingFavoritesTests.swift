import Foundation
import XCTest
@testable import NotchDeckCore

final class PagingFavoritesTests: XCTestCase {
    // MARK: Page index sync (dots <-> tab bar)

    func testPageSyncClamps() {
        XCTAssertEqual(PageSync.advanced(from: 0, by: -1, count: 5), 0)
        XCTAssertEqual(PageSync.advanced(from: 4, by: 1, count: 5), 4)
        XCTAssertEqual(PageSync.next(from: 1, count: 5), 2)
        XCTAssertEqual(PageSync.previous(from: 1, count: 5), 0)
        XCTAssertEqual(PageSync.advanced(from: 2, by: 0, count: 0), 0)
    }

    func testPageSyncTabRoundTrip() {
        for (i, tab) in Phase1Tab.allCases.enumerated() {
            XCTAssertEqual(PageSync.index(of: tab), i)
            XCTAssertEqual(PageSync.tab(at: i), tab)
        }
        XCTAssertEqual(PageSync.tab(at: 999), Phase1Tab.allCases.last)
        XCTAssertEqual(PageSync.tab(at: -3), Phase1Tab.allCases.first)
    }

    // MARK: Seek math

    func testSeekClamping() {
        XCTAssertEqual(SeekMath.clampedPosition(50, duration: 100), 50, accuracy: 0.001)
        XCTAssertEqual(SeekMath.clampedPosition(150, duration: 100), 100, accuracy: 0.001)
        XCTAssertEqual(SeekMath.clampedPosition(-5, duration: 100), 0, accuracy: 0.001)
        XCTAssertEqual(SeekMath.clampedPosition(42, duration: 0), 42, accuracy: 0.001) // unknown duration: lower bound only
        XCTAssertEqual(SeekMath.remaining(position: 30, duration: 100), 70, accuracy: 0.001)
        XCTAssertEqual(SeekMath.remaining(position: 150, duration: 100), 0, accuracy: 0.001)
        XCTAssertEqual(SeekMath.fraction(position: 25, duration: 100), 0.25, accuracy: 0.001)
        XCTAssertEqual(SeekMath.fraction(position: 25, duration: 0), 0, accuracy: 0.001)
    }

    // MARK: Local favorites (players without a native like API)

    func testFavoritesToggleAndPersistence() {
        let defaults = UserDefaults(suiteName: "FavTests-\(UUID().uuidString)")!
        let store = FavoritesStore(defaults: defaults)
        XCTAssertFalse(store.isFavorite("spotify:track:1"))
        XCTAssertTrue(store.toggle("spotify:track:1"))
        XCTAssertTrue(store.isFavorite("spotify:track:1"))
        XCTAssertFalse(store.toggle("spotify:track:1"))
        XCTAssertFalse(store.isFavorite("spotify:track:1"))

        _ = store.toggle("spotify:track:2")
        let reloaded = FavoritesStore(defaults: defaults)
        XCTAssertTrue(reloaded.isFavorite("spotify:track:2"))
        XCTAssertEqual(reloaded.favoriteIDs, ["spotify:track:2"])
    }
}
