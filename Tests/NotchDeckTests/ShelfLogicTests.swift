import Foundation
import XCTest
@testable import NotchDeckCore

final class ShelfLogicTests: XCTestCase {
    private func item(_ key: String, copiedBytes: Int64 = 0, added: Date = Date()) -> ShelfItem {
        ShelfItem(kind: .file, displayName: key, storedRelativePath: copiedBytes > 0 ? "f.bin" : nil,
                  byteSize: copiedBytes, dateAdded: added, dedupKey: key)
    }

    // MARK: Persistence (index JSON round-trip)

    func testIndexRoundTrip() throws {
        let items = [
            ShelfItem(kind: .text, displayName: "hello", text: "hello world", byteSize: 11,
                      dedupKey: ShelfLogic.dedupKey(text: "hello world")),
            ShelfItem(kind: .url, displayName: "apple.com", urlString: "https://www.apple.com",
                      dedupKey: ShelfLogic.dedupKey(urlString: "https://www.apple.com")),
            ShelfItem(kind: .image, displayName: "p.png", storedRelativePath: "abc/p.png",
                      byteSize: 2048, dedupKey: "copied:p.png:2048"),
        ]
        let data = try JSONEncoder().encode(items)
        let decoded = try JSONDecoder().decode([ShelfItem].self, from: data)
        XCTAssertEqual(decoded, items)
    }

    // MARK: De-duplication

    func testFilterDuplicates() {
        let existing = [item("path:/tmp/a.txt")]
        let candidates = [item("path:/tmp/a.txt"), item("path:/tmp/b.txt"), item("path:/tmp/b.txt")]
        let fresh = ShelfLogic.filterDuplicates(candidates, existing: existing)
        XCTAssertEqual(fresh.map(\.dedupKey), ["path:/tmp/b.txt"])
    }

    func testDedupKeysAreStable() {
        XCTAssertEqual(ShelfLogic.dedupKey(text: "hello"), ShelfLogic.dedupKey(text: "hello"))
        XCTAssertNotEqual(ShelfLogic.dedupKey(text: "hello"), ShelfLogic.dedupKey(text: "hellp"))
        XCTAssertEqual(ShelfLogic.stableHash("hello"), ShelfLogic.stableHash("hello"))
    }

    // MARK: Storage cap

    func testCopiedBytesCountsCopiedOnly() {
        let items = [item("a", copiedBytes: 100), item("path:/tmp/ref.txt"), item("b", copiedBytes: 50)]
        XCTAssertEqual(ShelfLogic.copiedBytes(items), 150)
    }

    func testExceedsCap() {
        let existing = [item("a", copiedBytes: 900)]
        XCTAssertTrue(ShelfLogic.exceedsCap(incomingBytes: 200, existing: existing, capBytes: 1000))
        XCTAssertFalse(ShelfLogic.exceedsCap(incomingBytes: 100, existing: existing, capBytes: 1000))
        XCTAssertFalse(ShelfLogic.exceedsCap(incomingBytes: 0, existing: existing, capBytes: 1000))
    }

    // MARK: Auto-clear + availability (stale handling model)

    func testItemsOlderThan() {
        let now = Date(timeIntervalSinceReferenceDate: 10_000_000)
        let old = item("old", added: now.addingTimeInterval(-31 * 86400))
        let fresh = item("fresh", added: now.addingTimeInterval(-86400))
        XCTAssertEqual(ShelfLogic.itemsOlderThan(days: 30, now: now, items: [old, fresh]).map(\.dedupKey), ["old"])
        XCTAssertTrue(ShelfLogic.itemsOlderThan(days: 0, now: now, items: [old]).isEmpty)
    }

    func testAvailabilityForStaleBookmark() {
        let file = item("path:/gone.txt")
        XCTAssertEqual(ShelfLogic.availability(for: file, hasResolvedURL: false), .missing)
        XCTAssertEqual(ShelfLogic.availability(for: file, hasResolvedURL: true), .available)

        let text = ShelfItem(kind: .text, displayName: "t", text: "hi", dedupKey: "text:x")
        XCTAssertEqual(ShelfLogic.availability(for: text, hasResolvedURL: false), .available)
    }
}
