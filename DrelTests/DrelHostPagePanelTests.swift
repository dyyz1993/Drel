import XCTest
import WebKit
@testable import Drel

@MainActor
final class DrelHostPagePanelTests: XCTestCase {
    private let exampleURL = URL(string: "https://drel.app/lab/examples/gyro-charge/v1/index.html")!
    private let allowsExample: (URL) -> Bool = { SDKLabBridgeHost.LabSite.isExampleURL($0) }

    private func makeController(
        presentation: DrelHostPageViewController.Presentation = .sheet
    ) -> DrelHostPageViewController {
        let controller = DrelHostPageViewController(
            document: DrelHostPageDocument(initialURL: exampleURL, allowsURL: allowsExample),
            title: "陀螺充能",
            presentation: presentation,
            onDismiss: {}
        )
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        controller.view.layoutIfNeeded()
        return controller
    }

    // MARK: - The sheet detent

    func testSheetShowsEightyPercentOfTheHeight() {
        let controller = makeController()
        XCTAssertEqual(controller.sheetTopInset, 169, accuracy: 1, "844 * 0.2, rounded")
        XCTAssertEqual(controller.panelTopConstant, controller.sheetTopInset, accuracy: 0.5)
        XCTAssertEqual(controller.presentation, .sheet)
        XCTAssertFalse(controller.expandButton.isHidden, "the sheet offers 全屏")
    }

    func testFullscreenStartsAtTheTopAndHidesTheExpandButton() {
        let controller = makeController(presentation: .fullscreen)
        XCTAssertEqual(controller.panelTopConstant, 0, accuracy: 0.5)
        XCTAssertEqual(controller.presentation, .fullscreen)
        XCTAssertTrue(controller.expandButton.isHidden)
    }

    // MARK: - Dragging keeps the same web view

    /// The example pages do not define `window.BarkBridge` themselves; the
    /// panel's web view must carry the framework's document-start script, or
    /// `sensors` cannot be called from them (device pass on build 180).
    func testPageWebViewCarriesTheBridgeDocumentStartScript() throws {
        let controller = makeController()
        let webView = try XCTUnwrap(controller.pageWebView, "the panel builds its web view on load")
        let scripts = webView.configuration.userContentController.userScripts
        let bridge = scripts.filter {
            $0.injectionTime == WKUserScriptInjectionTime.atDocumentStart
                && $0.isForMainFrameOnly
                && $0.source.contains("window.BarkBridge = {")
                && $0.source.contains("messageHandlers.barkBridge.postMessage")
        }
        XCTAssertEqual(bridge.count, 1, "exactly one BarkBridge document-start script")
        XCTAssertTrue(scripts.contains { $0.source.contains("DrelRuntime") },
                      "the runtime contract script is still installed")
    }

    func testDraggingUpExpandsWithoutReplacingTheWebView() {
        UIView.setAnimationsEnabled(false)
        defer { UIView.setAnimationsEnabled(true) }
        let controller = makeController()
        let webView = controller.pageWebView

        controller.dragHeader(state: .began, translationY: 0, velocityY: 0)
        controller.dragHeader(state: .changed, translationY: -60, velocityY: -300)
        XCTAssertEqual(controller.panelTopConstant, controller.sheetTopInset - 60, accuracy: 0.5)
        XCTAssertEqual(controller.presentation, .sheet, "presentation only changes on release")

        controller.dragHeader(state: .ended, translationY: -60, velocityY: -300)
        XCTAssertEqual(controller.presentation, .fullscreen)
        XCTAssertEqual(controller.panelTopConstant, 0, accuracy: 0.5)
        XCTAssertTrue(controller.expandButton.isHidden)
        XCTAssertTrue(controller.pageWebView === webView, "the panel reuses its web view")
    }

    func testDraggingDownFromFullscreenRestoresTheSheet() {
        UIView.setAnimationsEnabled(false)
        defer { UIView.setAnimationsEnabled(true) }
        let controller = makeController(presentation: .fullscreen)
        let webView = controller.pageWebView

        controller.dragHeader(state: .began, translationY: 0, velocityY: 0)
        controller.dragHeader(state: .changed, translationY: 80, velocityY: 1200)
        controller.dragHeader(state: .ended, translationY: 80, velocityY: 1200)
        XCTAssertEqual(controller.presentation, .sheet)
        XCTAssertEqual(controller.panelTopConstant, controller.sheetTopInset, accuracy: 0.5)
        XCTAssertFalse(controller.expandButton.isHidden)
        XCTAssertTrue(controller.pageWebView === webView)
    }

    func testShortDragStaysOnTheSheetAndCannotOvershoot() {
        UIView.setAnimationsEnabled(false)
        defer { UIView.setAnimationsEnabled(true) }
        let controller = makeController()
        let inset = controller.sheetTopInset

        controller.dragHeader(state: .began, translationY: 0, velocityY: 0)
        controller.dragHeader(state: .changed, translationY: -20, velocityY: -80)
        controller.dragHeader(state: .ended, translationY: -20, velocityY: -80)
        XCTAssertEqual(controller.presentation, .sheet)
        XCTAssertEqual(controller.panelTopConstant, inset, accuracy: 0.5)

        controller.dragHeader(state: .began, translationY: 0, velocityY: 0)
        controller.dragHeader(state: .changed, translationY: 500, velocityY: 900)
        XCTAssertEqual(controller.panelTopConstant, inset, accuracy: 0.5, "cannot drag below the sheet detent")
        controller.dragHeader(state: .changed, translationY: -2000, velocityY: -900)
        XCTAssertEqual(controller.panelTopConstant, 0, accuracy: 0.5, "cannot drag past full screen")
        controller.dragHeader(state: .cancelled, translationY: -2000, velocityY: -900)
    }

    func testCancelledDragReturnsToWhereItStarted() {
        UIView.setAnimationsEnabled(false)
        defer { UIView.setAnimationsEnabled(true) }
        let controller = makeController()
        controller.dragHeader(state: .began, translationY: 0, velocityY: 0)
        controller.dragHeader(state: .changed, translationY: -120, velocityY: -600)
        controller.dragHeader(state: .cancelled, translationY: -120, velocityY: -600)
        XCTAssertEqual(controller.presentation, .sheet)
        XCTAssertEqual(controller.panelTopConstant, controller.sheetTopInset, accuracy: 0.5)
    }

    // MARK: - Navigation stays on the lab's example pages

    func testNavigationDecisionAllowsOnlyLabExampleURLsInTheMainFrame() {
        func decision(_ url: String, mainFrame: Bool = true, method: String = "GET") -> WKNavigationActionPolicy {
            DrelHostPagePolicy.navigationDecision(
                url: URL(string: url), isMainFrame: mainFrame, method: method, allowsURL: allowsExample
            )
        }
        XCTAssertEqual(decision(exampleURL.absoluteString), .allow)
        XCTAssertEqual(decision("https://drel.app/lab/examples/motion-compass/v1/index.html"), .allow)

        for blocked in [
            "https://example.com/lab/examples/gyro-charge/v1/index.html",
            "http://drel.app/lab/examples/gyro-charge/v1/index.html",
            "https://drel.app/lab/v1/",
            "https://drel.app/other/page.html",
            "https://drel.app.evil.io/lab/examples/gyro-charge/v1/index.html",
        ] {
            XCTAssertEqual(decision(blocked), .cancel, blocked)
        }
        XCTAssertEqual(decision(exampleURL.absoluteString, mainFrame: false), .cancel, "subframes never navigate")
        XCTAssertEqual(decision(exampleURL.absoluteString, method: "POST"), .cancel, "only GET and HEAD")
        XCTAssertEqual(
            DrelHostPagePolicy.navigationDecision(url: nil, isMainFrame: true, method: "GET", allowsURL: allowsExample),
            .cancel
        )
    }

    func testTheLabPageItselfIsNotAnExampleURL() {
        XCTAssertTrue(SDKLabBridgeHost.LabSite.isExampleURL(exampleURL))
        XCTAssertFalse(SDKLabBridgeHost.LabSite.isExampleURL(URL(string: "https://drel.app/lab/v1/")!))
        XCTAssertFalse(SDKLabBridgeHost.LabSite.isExampleURL(URL(string: "https://drel.app/")!))
    }

    // MARK: - Closing

    func testClosingStopsSensorStreamsBeforeRecyclingTheBridge() {
        let controller = makeController()
        controller.didPresent()
        controller.closePanel()
        XCTAssertTrue(controller.streamsWereStopped, "a gyroscope the example forgot to stop must not keep sampling")
        XCTAssertTrue(controller.bridgeWasRecycled)
    }

    func testCloseBeforeThePanelIsOnScreenWaitsForItAndDismissesOnce() {
        let controller = makeController()
        var dismissals = 0
        controller.dismissForTesting = { completion in
            dismissals += 1
            completion()
        }
        controller.closePanel()
        XCTAssertEqual(dismissals, 0, "a dismissal before the panel is presented would be dropped by UIKit")
        XCTAssertTrue(controller.streamsWereStopped, "streams stop at once either way")
        controller.didPresent()
        XCTAssertEqual(dismissals, 1)
        controller.closePanel()
        XCTAssertEqual(dismissals, 1, "a second close is a no-op")
    }

    // MARK: - Dragging the sheet on down closes it

    /// A presented panel whose dismissal reaches the test instead of UIKit.
    private func makeClosableController(
        presentation: DrelHostPageViewController.Presentation = .sheet,
        onDismiss: @escaping () -> Void
    ) -> DrelHostPageViewController {
        let controller = DrelHostPageViewController(
            document: DrelHostPageDocument(initialURL: exampleURL, allowsURL: allowsExample),
            title: "陀螺充能",
            presentation: presentation,
            onDismiss: onDismiss
        )
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        controller.view.layoutIfNeeded()
        controller.dismissForTesting = { completion in completion() }
        controller.didPresent()
        return controller
    }

    func testDraggingASheetOnDownPastItsTopEdgeClosesItLikeTheButton() {
        UIView.setAnimationsEnabled(false)
        defer { UIView.setAnimationsEnabled(true) }
        var dismissed = false
        let controller = makeClosableController { dismissed = true }

        controller.dragHeader(state: .began, translationY: 0, velocityY: 0)
        controller.dragHeader(state: .changed, translationY: 130, velocityY: 300)
        XCTAssertEqual(
            controller.panelTopConstant, controller.sheetTopInset, accuracy: 0.5,
            "the panel waits at the sheet while the finger goes on down"
        )
        XCTAssertFalse(dismissed, "nothing is closed before the finger lifts")
        controller.dragHeader(state: .ended, translationY: 130, velocityY: 300)

        XCTAssertTrue(dismissed)
        XCTAssertTrue(controller.streamsWereStopped, "the drag closes through the same path as the button")
        XCTAssertTrue(controller.bridgeWasRecycled)
    }

    func testAShortDragDownFromTheSheetLeavesItOpenOnTheSheet() {
        UIView.setAnimationsEnabled(false)
        defer { UIView.setAnimationsEnabled(true) }
        var dismissed = false
        let controller = makeClosableController { dismissed = true }

        controller.dragHeader(state: .began, translationY: 0, velocityY: 0)
        controller.dragHeader(state: .changed, translationY: 80, velocityY: 300)
        controller.dragHeader(state: .ended, translationY: 80, velocityY: 300)

        XCTAssertFalse(dismissed, "80 pt is short of \(Int(DrelHostPageViewController.dismissDragDistance))")
        XCTAssertEqual(controller.presentation, .sheet)
        XCTAssertEqual(controller.panelTopConstant, controller.sheetTopInset, accuracy: 0.5, "it springs back to the 80% line")
    }

    func testAFlingDownFromTheSheetClosesIt() {
        UIView.setAnimationsEnabled(false)
        defer { UIView.setAnimationsEnabled(true) }
        var dismissed = false
        let controller = makeClosableController { dismissed = true }

        controller.dragHeader(state: .began, translationY: 0, velocityY: 0)
        controller.dragHeader(state: .changed, translationY: 60, velocityY: 1600)
        controller.dragHeader(state: .ended, translationY: 60, velocityY: 1600)

        XCTAssertTrue(dismissed, "a short but fast downward fling is a close as well")
    }

    func testAFlingThatIsLetGoAboveTheSheetDoesNotCloseThePanel() {
        UIView.setAnimationsEnabled(false)
        defer { UIView.setAnimationsEnabled(true) }
        var dismissed = false
        let controller = makeClosableController { dismissed = true }

        // Up towards full screen, then back down fast, let go 10 pt above
        // the 80% line: the speed alone must not close the panel.
        controller.dragHeader(state: .began, translationY: 0, velocityY: 0)
        controller.dragHeader(state: .changed, translationY: -200, velocityY: -800)
        controller.dragHeader(state: .changed, translationY: -10, velocityY: 1600)
        controller.dragHeader(state: .ended, translationY: -10, velocityY: 1600)

        XCTAssertFalse(dismissed)
        XCTAssertEqual(controller.presentation, .sheet)
    }

    func testDraggingDownFromAFullscreenPanelOnlyRestoresTheSheet() {
        UIView.setAnimationsEnabled(false)
        defer { UIView.setAnimationsEnabled(true) }
        var dismissed = false
        let controller = makeClosableController(presentation: .fullscreen) { dismissed = true }

        controller.dragHeader(state: .began, translationY: 0, velocityY: 0)
        controller.dragHeader(state: .changed, translationY: 300, velocityY: 1500)
        controller.dragHeader(state: .ended, translationY: 300, velocityY: 1500)

        XCTAssertFalse(dismissed, "a full-screen page is closed with the button, not by a drag")
        XCTAssertEqual(controller.presentation, .sheet, "the first drag down brings it back to the 80% line")
        XCTAssertEqual(controller.panelTopConstant, controller.sheetTopInset, accuracy: 0.5)
    }
}
