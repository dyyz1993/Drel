import XCTest

final class SDKLabDragPositionTests: XCTestCase {
    private let screen = CGRect(x: 20, y: 50, width: 400, height: 1_000)

    private func webView(_ top: CGFloat, _ height: CGFloat) -> CGRect {
        CGRect(x: 52, y: top, width: 336, height: height)
    }

    func testUsesWindowOriginForBothDirections() {
        XCTAssertEqual(SDKLabDragPosition.startY(in: screen, avoiding: [], tooLow: true), 850)
        XCTAssertEqual(SDKLabDragPosition.startY(in: screen, avoiding: [], tooLow: false), 250)
    }

    func testSkipsConsecutiveCoveredCandidatesInOrder() {
        let frames = [webView(840, 20), webView(740, 20), webView(240, 120)]
        XCTAssertEqual(SDKLabDragPosition.startY(in: screen, avoiding: frames, tooLow: true), 650)
        XCTAssertEqual(SDKLabDragPosition.startY(in: screen, avoiding: frames, tooLow: false), 450)
    }

    func testBothEightPointMarginsAreInclusive() {
        let frames = [webView(858, 20), webView(222, 20)]
        XCTAssertEqual(SDKLabDragPosition.startY(in: screen, avoiding: frames, tooLow: true), 750)
        XCTAssertEqual(SDKLabDragPosition.startY(in: screen, avoiding: frames, tooLow: false), 350)
    }

    func testJustOutsideMarginsIsUsable() {
        let frames = [webView(858.5, 20), webView(221.5, 20)]
        XCTAssertEqual(SDKLabDragPosition.startY(in: screen, avoiding: frames, tooLow: true), 850)
        XCTAssertEqual(SDKLabDragPosition.startY(in: screen, avoiding: frames, tooLow: false), 250)
    }

    func testLastCandidateIsUsedWhenOnlyItIsClear() {
        let frames = [webView(240, 620)]
        XCTAssertEqual(SDKLabDragPosition.startY(in: screen, avoiding: frames, tooLow: true), 950)
        XCTAssertEqual(SDKLabDragPosition.startY(in: screen, avoiding: frames, tooLow: false), 170)
    }

    func testFallsBackToPreferredStartWhenEverythingIsCovered() {
        XCTAssertEqual(SDKLabDragPosition.startY(in: screen, avoiding: [screen], tooLow: true), 850)
        XCTAssertEqual(SDKLabDragPosition.startY(in: screen, avoiding: [screen], tooLow: false), 250)
    }
}
