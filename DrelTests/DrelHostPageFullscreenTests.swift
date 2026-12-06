import XCTest
import UIKit
import WebKit
import WebBridgeKit
@testable import Drel

/// The example panel's answer to the page's `fullscreen` action, and the
/// `wbk-blob` handler its web view needs to show a picture the page received.
@MainActor
final class DrelHostPageFullscreenTests: XCTestCase {
    private let exampleURL = URL(string: "https://drel.app/lab/examples/immersive-reading/v1/index.html")!

    /// The example pages plus `about:blank`, so a test can load its own HTML
    /// into the panel's real web view.
    private var allowsTestDocument: (URL) -> Bool {
        { SDKLabBridgeHost.LabSite.isExampleURL($0) || $0.absoluteString == "about:blank" }
    }

    private func makeController(
        presentation: DrelHostPageViewController.Presentation = .sheet,
        onDismiss: @escaping () -> Void = {}
    ) -> DrelHostPageViewController {
        UIView.setAnimationsEnabled(false)
        let controller = DrelHostPageViewController(
            document: DrelHostPageDocument(initialURL: exampleURL, allowsURL: allowsTestDocument),
            title: "沉浸阅读",
            presentation: presentation,
            onDismiss: onDismiss
        )
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        controller.view.layoutIfNeeded()
        return controller
    }

    /// What `WebFullscreenHandler` posts when the page calls `fullscreen`.
    private func switchFullscreen(
        _ controller: DrelHostPageViewController, _ enabled: Bool, from webView: WKWebView? = nil
    ) {
        NotificationCenter.default.post(
            name: .webBridgeKitFullscreenChanged,
            object: webView ?? controller.pageWebView,
            userInfo: ["enabled": enabled]
        )
    }

    // MARK: - Switching

    func testFullscreenHidesTheHeaderAndGivesThePageTheWholeScreen() throws {
        defer { UIView.setAnimationsEnabled(true) }
        let controller = makeController()
        let webView = try XCTUnwrap(controller.pageWebView)
        XCTAssertEqual(webView.frame.minY, controller.header.frame.maxY, accuracy: 0.5, "the page starts under the header")
        XCTAssertFalse(controller.prefersStatusBarHidden)
        XCTAssertTrue(controller.revealHeaderButton.isHidden, "no edge control while the header is there")

        switchFullscreen(controller, true)
        controller.view.layoutIfNeeded()

        XCTAssertTrue(controller.runtimeFullscreenEnabled)
        XCTAssertTrue(controller.header.isHidden)
        XCTAssertFalse(controller.revealHeaderButton.isHidden, "the edge control is the way back")
        XCTAssertEqual(controller.revealHeaderButton.accessibilityLabel, "显示标题栏")
        XCTAssertEqual(controller.presentation, .fullscreen)
        XCTAssertEqual(controller.panelTopConstant, 0, accuracy: 0.5)
        XCTAssertEqual(webView.frame.minY, controller.view.safeAreaInsets.top, accuracy: 0.5, "the page starts at the safe area")
        XCTAssertTrue(controller.prefersStatusBarHidden)
        XCTAssertTrue(controller.pageWebView === webView, "the same web view, so the page keeps its scroll position")
        XCTAssertEqual(controller.revealHeaderButton.frame.minX, 8, accuracy: 0.5)
    }

    func testFullscreenAskedByAnotherWebViewIsIgnored() throws {
        defer { UIView.setAnimationsEnabled(true) }
        let controller = makeController()
        let otherWebView = WKWebView(frame: .zero)

        switchFullscreen(controller, true, from: otherWebView)
        controller.view.layoutIfNeeded()

        XCTAssertFalse(controller.runtimeFullscreenEnabled)
        XCTAssertFalse(controller.header.isHidden)
        XCTAssertEqual(controller.presentation, .sheet)
        XCTAssertEqual(try XCTUnwrap(controller.pageWebView).frame.minY, controller.header.frame.maxY, accuracy: 0.5)
    }

    func testAMalformedNoticeIsIgnored() throws {
        defer { UIView.setAnimationsEnabled(true) }
        let controller = makeController()
        NotificationCenter.default.post(
            name: .webBridgeKitFullscreenChanged,
            object: controller.pageWebView,
            userInfo: ["enabled": "yes"]
        )
        XCTAssertFalse(controller.runtimeFullscreenEnabled)
        XCTAssertEqual(controller.presentation, .sheet)
    }

    func testLeavingFullscreenBringsTheHeaderBackAndReturnsToTheSheet() throws {
        defer { UIView.setAnimationsEnabled(true) }
        let controller = makeController()
        let webView = try XCTUnwrap(controller.pageWebView)
        switchFullscreen(controller, true)
        controller.view.layoutIfNeeded()
        let fullscreenTop = webView.frame.minY

        switchFullscreen(controller, false)
        controller.view.layoutIfNeeded()

        XCTAssertFalse(controller.runtimeFullscreenEnabled)
        XCTAssertFalse(controller.header.isHidden)
        XCTAssertTrue(controller.revealHeaderButton.isHidden)
        XCTAssertEqual(controller.presentation, .sheet)
        XCTAssertEqual(controller.panelTopConstant, controller.sheetTopInset, accuracy: 0.5)
        XCTAssertFalse(controller.prefersStatusBarHidden)
        XCTAssertEqual(webView.frame.minY, controller.header.frame.maxY, accuracy: 0.5, "under the header again")
        XCTAssertGreaterThan(webView.frame.minY, fullscreenTop)
    }

    func testLeavingFullscreenKeepsAFullscreenTheUserDraggedTo() throws {
        defer { UIView.setAnimationsEnabled(true) }
        let controller = makeController(presentation: .fullscreen)

        switchFullscreen(controller, true)
        controller.view.layoutIfNeeded()
        XCTAssertTrue(controller.header.isHidden)

        switchFullscreen(controller, false)
        controller.view.layoutIfNeeded()

        XCTAssertEqual(controller.presentation, .fullscreen, "the panel was fullscreen before the page asked")
        XCTAssertFalse(controller.header.isHidden)
        XCTAssertEqual(try XCTUnwrap(controller.pageWebView).frame.minY, controller.header.frame.maxY, accuracy: 0.5)
    }

    func testSayingTheSameThingTwiceChangesNothing() throws {
        defer { UIView.setAnimationsEnabled(true) }
        let controller = makeController()
        switchFullscreen(controller, false)
        XCTAssertFalse(controller.runtimeFullscreenEnabled, "leaving a fullscreen it never entered is a no-op")

        switchFullscreen(controller, true)
        controller.view.layoutIfNeeded()
        let top = try XCTUnwrap(controller.pageWebView).frame.minY
        switchFullscreen(controller, true)
        XCTAssertTrue(controller.header.isHidden)
        XCTAssertEqual(try XCTUnwrap(controller.pageWebView).frame.minY, top, accuracy: 0.5)
    }

    /// `prefersStatusBarHidden` reads `presentation`. UIKit has to be asked
    /// about the status bar only once `presentation` is the new one: asked
    /// while the panel was still on the sheet, it was told "shown" and a
    /// fullscreen page kept the status bar (seen on a simulator after #100).
    func testTheStatusBarIsAskedAboutOnlyOnceThePresentationChanged() {
        defer { UIView.setAnimationsEnabled(true) }
        let controller = makeController()
        var answers: [Bool] = []
        controller.onStatusBarAppearanceRefresh = { [weak controller] in
            answers.append(controller?.prefersStatusBarHidden ?? false)
        }

        switchFullscreen(controller, true)
        controller.view.layoutIfNeeded()
        XCTAssertEqual(answers.last, true, "fullscreen: the last answer UIKit gets is「hidden」")
        XCTAssertFalse(answers.contains(false), "and nothing asked before the presentation changed: \(answers)")

        answers.removeAll()
        switchFullscreen(controller, false)
        controller.view.layoutIfNeeded()
        XCTAssertEqual(answers.last, false, "back on the sheet the status bar is shown again")

        // The user dragging a fullscreen panel down to the sheet is not a
        // `fullscreen` call, so the status bar comes back through `settle`.
        switchFullscreen(controller, true)
        controller.view.layoutIfNeeded()
        answers.removeAll()
        controller.dragHeader(state: .began, translationY: 0, velocityY: 0)
        controller.dragHeader(state: .changed, translationY: 80, velocityY: 1200)
        controller.dragHeader(state: .ended, translationY: 80, velocityY: 1200)
        controller.view.layoutIfNeeded()
        XCTAssertEqual(controller.presentation, .sheet)
        XCTAssertEqual(answers.last, false, "dragged back to the sheet: shown again")
    }

    // MARK: - The edge control

    func testTheEdgeControlBringsTheHeaderBackWithoutEndingThePagesFullscreen() throws {
        defer { UIView.setAnimationsEnabled(true) }
        let controller = makeController()
        let webView = try XCTUnwrap(controller.pageWebView)
        switchFullscreen(controller, true)
        controller.view.layoutIfNeeded()

        controller.revealHeaderButton.sendActions(for: .touchUpInside)
        controller.view.layoutIfNeeded()

        XCTAssertFalse(controller.header.isHidden)
        XCTAssertTrue(controller.revealHeaderButton.isHidden, "the control goes away once the header is back")
        XCTAssertTrue(controller.runtimeFullscreenEnabled, "the page still believes it is fullscreen")
        XCTAssertEqual(controller.presentation, .fullscreen)
        XCTAssertEqual(webView.frame.minY, controller.header.frame.maxY, accuracy: 0.5)

        // The page's own exit still brings the panel back to its detent.
        switchFullscreen(controller, false)
        controller.view.layoutIfNeeded()
        XCTAssertEqual(controller.presentation, .sheet)
        XCTAssertFalse(controller.header.isHidden)
        XCTAssertFalse(controller.runtimeFullscreenEnabled)
    }

    /// The container decides: dragged off the full detent, the page's
    /// fullscreen ends with it and the page is told once, by the host.
    func testDraggingTheHeaderBackAfterRevealingItEndsThePagesFullscreen() throws {
        defer { UIView.setAnimationsEnabled(true) }
        let controller = makeController()
        var told: [Bool] = []
        controller.onHostFullscreenChange = { told.append($0) }
        switchFullscreen(controller, true)
        controller.view.layoutIfNeeded()
        controller.revealHeaderButton.sendActions(for: .touchUpInside)

        controller.dragHeader(state: .began, translationY: 0, velocityY: 0)
        controller.dragHeader(state: .changed, translationY: 80, velocityY: 1200)
        controller.dragHeader(state: .ended, translationY: 80, velocityY: 1200)
        controller.view.layoutIfNeeded()

        XCTAssertEqual(controller.presentation, .sheet, "a revealed header still drags")
        XCTAssertFalse(controller.prefersStatusBarHidden, "the status bar is back on the sheet")
        XCTAssertFalse(controller.runtimeFullscreenEnabled, "the container left fullscreen, so the page's fullscreen ends with it")
        XCTAssertFalse(controller.header.isHidden, "and the header is there on the sheet")
        XCTAssertEqual(told, [false], "the page is told once, by the host")
    }

    /// The framework announces the page's own call with `source: "page"`;
    /// the host must not repeat it.
    func testThePagesOwnCallsAreNotRepeatedByTheHost() {
        defer { UIView.setAnimationsEnabled(true) }
        let controller = makeController()
        var told: [Bool] = []
        controller.onHostFullscreenChange = { told.append($0) }

        switchFullscreen(controller, true)
        controller.view.layoutIfNeeded()
        switchFullscreen(controller, false)
        controller.view.layoutIfNeeded()

        XCTAssertEqual(told, [], "entering and leaving by the page's own calls announce nothing from the host")
    }

    func testClosingAFullscreenPanelTellsThePageBeforeItGoes() {
        defer { UIView.setAnimationsEnabled(true) }
        var dismissed = false
        let controller = makeController(onDismiss: { dismissed = true })
        var told: [Bool] = []
        controller.onHostFullscreenChange = { told.append($0) }
        controller.dismissForTesting = { done in done() }
        controller.didPresent()
        switchFullscreen(controller, true)
        controller.view.layoutIfNeeded()

        controller.closePanel()

        XCTAssertTrue(dismissed)
        XCTAssertEqual(told, [false], "a page in fullscreen hears that it is over")
    }

    /// Putting the header back does not end the fullscreen: the panel is
    /// still on the full detent, so the page is told nothing.
    func testRevealingTheHeaderAloneTellsThePageNothing() {
        defer { UIView.setAnimationsEnabled(true) }
        let controller = makeController()
        var told: [Bool] = []
        controller.onHostFullscreenChange = { told.append($0) }
        switchFullscreen(controller, true)
        controller.view.layoutIfNeeded()

        controller.revealHeaderButton.sendActions(for: .touchUpInside)
        controller.view.layoutIfNeeded()

        XCTAssertTrue(controller.runtimeFullscreenEnabled)
        XCTAssertEqual(controller.presentation, .fullscreen)
        XCTAssertEqual(told, [])
    }

    func testClosingWhileFullscreenStillStopsTheStreamsAndDismisses() {
        defer { UIView.setAnimationsEnabled(true) }
        var dismissed = false
        let controller = makeController(onDismiss: { dismissed = true })
        controller.dismissForTesting = { done in done() }
        controller.didPresent()
        switchFullscreen(controller, true)
        controller.view.layoutIfNeeded()

        controller.closePanel()

        XCTAssertTrue(dismissed)
        XCTAssertTrue(controller.streamsWereStopped, "a fullscreen page's streams stop on close like any other")
        XCTAssertTrue(controller.bridgeWasRecycled)
    }

    // MARK: - Pictures the page received

    /// `pickImage` and `captureScreenshot` hand back `wbk-blob://` addresses.
    /// The panel builds its own web view configuration, so it has to register
    /// the scheme handler itself or the example pages get a picture they
    /// cannot show. A second image with an unknown token proves a failure is
    /// visible too, so the first one passing is not vacuous.
    func testThePageWebViewShowsABlobImageAndReportsAMissingOne() throws {
        let controller = makeController()
        let webView = try XCTUnwrap(controller.pageWebView)

        let picture = UIGraphicsImageRenderer(size: CGSize(width: 6, height: 6)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 6, height: 6))
        }
        let png = try XCTUnwrap(picture.pngData())
        let taskID = UUID().uuidString
        let blob = try WebBlobStore.shared.stage(
            appID: "DrelHostPageFullscreenTests", taskID: taskID, data: png, fileExtension: "png", mimeType: "image/png"
        )
        defer { WebBlobStore.shared.removeTask(appID: "DrelHostPageFullscreenTests", taskID: taskID) }
        let html = """
        <!doctype html><html><head><title>pending</title><script>
        function report() {
          if (window.real !== undefined && window.missing !== undefined) {
            document.title = window.real + '|' + window.missing;
          }
        }
        </script></head><body>
        <img src="\(WebBlobStore.shared.url(for: blob))" onload="window.real=this.naturalWidth;report()" onerror="window.real='error';report()">
        <img src="wbk-blob://00000000000000000000000000000000/missing.png" onload="window.missing=this.naturalWidth;report()" onerror="window.missing='error';report()">
        </body></html>
        """
        webView.loadHTMLString(html, baseURL: nil)

        // WKWebView reports on the main thread: pump the run loop until the
        // page has an answer for both pictures. The title is empty for a
        // moment while the new document commits, so wait for the answer's
        // shape, not for "not pending".
        let deadline = Date().addingTimeInterval(15)
        while !(webView.title ?? "").contains("|"), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }

        // The renderer draws at the screen scale, so the picture's pixel
        // width is 6 points × that scale: check it decoded, not an exact size.
        let parts = (webView.title ?? "").split(separator: "|")
        XCTAssertEqual(parts.count, 2, "both pictures reported: \(webView.title ?? "")")
        XCTAssertEqual(parts.last, "error", "an unknown token fails instead of showing nothing")
        XCTAssertGreaterThan(Int(parts.first ?? "0") ?? 0, 0, "the staged picture decoded with a real width")
        webView.stopLoading()
    }
}
