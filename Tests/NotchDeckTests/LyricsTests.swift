import Foundation
import XCTest
@testable import NotchDeckCore

final class LyricsTests: XCTestCase {
    func testParseTrimsAndDropsEmptyLines() {
        let raw = "\n  First line  \n\nSecond line\n   \nThird line\n"
        let lyrics = LyricsParser.parse(raw)
        XCTAssertEqual(lyrics.lines, ["First line", "Second line", "Third line"])
    }

    func testParseNilIsEmpty() {
        XCTAssertTrue(LyricsParser.parse(nil).isEmpty)
        XCTAssertTrue(LyricsParser.parse("").isEmpty)
        XCTAssertTrue(LyricsParser.parse("  \n \n").isEmpty)
    }

    func testCurrentAndNextByProportion() {
        let lyrics = LyricsTrack(lines: ["A", "B", "C", "D"]) // 100s duration -> 25s per line
        let at0 = lyrics.currentAndNext(at: 0, duration: 100)
        XCTAssertEqual(at0.current, "A")
        XCTAssertEqual(at0.next, "B")

        let at30 = lyrics.currentAndNext(at: 30, duration: 100)
        XCTAssertEqual(at30.current, "B")
        XCTAssertEqual(at30.next, "C")

        let at99 = lyrics.currentAndNext(at: 99, duration: 100)
        XCTAssertEqual(at99.current, "D")
        XCTAssertNil(at99.next)
    }

    func testCurrentClampsOutOfRange() {
        let lyrics = LyricsTrack(lines: ["Only"])
        XCTAssertEqual(lyrics.currentIndex(at: -50, duration: 100), 0)
        XCTAssertEqual(lyrics.currentIndex(at: 9999, duration: 100), 0)
        XCTAssertEqual(lyrics.currentIndex(at: 50, duration: 0), 0) // unknown duration -> first line
    }
}
