import XCTest
@testable import Safarier

final class DshTokenPreviewTests: XCTestCase {
    func testMasksMiddleAndKeepsFourCharactersAtEachEnd() {
        XCTAssertEqual(DshTokenPreview.masked("abcdefghijklmno"), "abcd••••lmno")
    }

    func testMasksShortTokensCompletely() {
        XCTAssertEqual(DshTokenPreview.masked("abcdefgh"), "••••")
        XCTAssertEqual(DshTokenPreview.masked("a"), "••••")
    }
}
