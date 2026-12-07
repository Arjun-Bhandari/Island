import XCTest
@testable import Island

final class ScriptLogBufferTests: XCTestCase {
    func testSplitLinesCompleteChunk() {
        let (lines, carry) = ScriptLogBuffer.splitLines(from: "first\nsecond\n", carry: "")
        XCTAssertEqual(lines, ["first", "second"])
        XCTAssertEqual(carry, "")
    }

    func testSplitLinesCarriesPartialLineAcrossChunks() {
        let (lines1, carry1) = ScriptLogBuffer.splitLines(from: "fir", carry: "")
        XCTAssertEqual(lines1, [])
        XCTAssertEqual(carry1, "fir")

        let (lines2, carry2) = ScriptLogBuffer.splitLines(from: "st\nsec", carry: carry1)
        XCTAssertEqual(lines2, ["first"])
        XCTAssertEqual(carry2, "sec")
    }

    func testAppendBoundedTruncatesToMostRecent() {
        var lines = ["a", "b", "c"]
        ScriptLogBuffer.appendBounded(["d", "e"], to: &lines, max: 4)
        XCTAssertEqual(lines, ["b", "c", "d", "e"])
    }

    func testAppendBoundedIgnoresEmptyInput() {
        var lines = ["a"]
        ScriptLogBuffer.appendBounded([], to: &lines, max: 10)
        XCTAssertEqual(lines, ["a"])
    }
}
