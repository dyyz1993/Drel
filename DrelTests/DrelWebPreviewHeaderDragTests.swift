import XCTest
@testable import Drel

@MainActor
final class DrelWebPreviewHeaderDragTests: XCTestCase {
    private func makeSheet() -> DrelWebPreviewViewController {
        let controller = DrelWebPreviewViewController(
            grant: URL(string: "https://p-0123456789abcdef0123456789abcdef.vot.19930810.xyz:8443/__grant?t=a.b")!,
            title: "拖拽测试",
            presentation: .sheet,
            onReady: {},
            onDismiss: { _ in }
        )
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        controller.view.layoutIfNeeded()
        return controller
    }

    func testSheetRestsAtHalfHeightAndTracksTheFingerWithinDetents() {
        let controller = makeSheet()
        let inset = controller.sheetTopInset
        XCTAssertEqual(inset, 380, accuracy: 1)
        XCTAssertEqual(controller.panelTopConstant, inset, accuracy: 0.5)
        XCTAssertEqual(controller.presentation, .sheet)

        controller.dragHeader(state: .began, translationY: 0, velocityY: 0)
        controller.dragHeader(state: .changed, translationY: -100, velocityY: -400)
        XCTAssertEqual(controller.panelTopConstant, inset - 100, accuracy: 0.5)
        XCTAssertEqual(controller.presentation, .sheet, "presentation only changes on release")

        controller.dragHeader(state: .changed, translationY: -2000, velocityY: -4000)
        XCTAssertEqual(controller.panelTopConstant, 0, accuracy: 0.5, "cannot drag past fullscreen")

        controller.dragHeader(state: .changed, translationY: 500, velocityY: 900)
        XCTAssertEqual(controller.panelTopConstant, inset, accuracy: 0.5, "cannot drag below the sheet detent")
    }

    func testShortDragReturnsToSheetAndLongDragExpands() {
        UIView.setAnimationsEnabled(false)
        defer { UIView.setAnimationsEnabled(true) }
        let controller = makeSheet()
        let inset = controller.sheetTopInset

        controller.dragHeader(state: .began, translationY: 0, velocityY: 0)
        controller.dragHeader(state: .changed, translationY: -40, velocityY: -120)
        controller.dragHeader(state: .ended, translationY: -40, velocityY: -120)
        XCTAssertEqual(controller.presentation, .sheet)
        XCTAssertEqual(controller.panelTopConstant, inset, accuracy: 0.5)
        XCTAssertFalse(controller.expandButton.isHidden)

        controller.dragHeader(state: .began, translationY: 0, velocityY: 0)
        controller.dragHeader(state: .changed, translationY: -200, velocityY: -300)
        controller.dragHeader(state: .ended, translationY: -200, velocityY: -300)
        XCTAssertEqual(controller.presentation, .fullscreen)
        XCTAssertEqual(controller.panelTopConstant, 0, accuracy: 0.5)
        XCTAssertTrue(controller.expandButton.isHidden)
    }

    func testFastFlickExpandsAndDragDownFromFullscreenReturnsToSheet() {
        UIView.setAnimationsEnabled(false)
        defer { UIView.setAnimationsEnabled(true) }
        let controller = makeSheet()
        let inset = controller.sheetTopInset

        controller.dragHeader(state: .began, translationY: 0, velocityY: 0)
        controller.dragHeader(state: .changed, translationY: -25, velocityY: -1500)
        controller.dragHeader(state: .ended, translationY: -25, velocityY: -1500)
        XCTAssertEqual(controller.presentation, .fullscreen, "a fast upward flick expands even with little travel")

        controller.dragHeader(state: .began, translationY: 0, velocityY: 0)
        controller.dragHeader(state: .changed, translationY: 60, velocityY: 1400)
        controller.dragHeader(state: .ended, translationY: 60, velocityY: 1400)
        XCTAssertEqual(controller.presentation, .sheet, "a downward flick from fullscreen restores the sheet")
        XCTAssertEqual(controller.panelTopConstant, inset, accuracy: 0.5)
    }

    func testCancelledDragReturnsToWhereItStarted() {
        UIView.setAnimationsEnabled(false)
        defer { UIView.setAnimationsEnabled(true) }
        let controller = makeSheet()
        controller.dragHeader(state: .began, translationY: 0, velocityY: 0)
        controller.dragHeader(state: .changed, translationY: -300, velocityY: -800)
        controller.dragHeader(state: .cancelled, translationY: -300, velocityY: -800)
        XCTAssertEqual(controller.presentation, .sheet)
        XCTAssertEqual(controller.panelTopConstant, controller.sheetTopInset, accuracy: 0.5)
    }
}
