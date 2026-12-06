import XCTest
import UIKit
import WebBridgeKit
@testable import Drel

/// `pickImage` and `captureScreenshot` hand the lab page `wbk-blob://`
/// addresses. The lab builds its own web view configuration, so it has to
/// register the scheme handler itself; before it did, the card drew a grey
/// box where the picture belonged (post-deploy check of #100, 2026-12-06).
/// A second image with an unknown token proves a failure is visible too, so
/// the first one passing is not vacuous.
@MainActor
final class SDKLabBridgeHostBlobTests: XCTestCase {
    func testTheLabWebViewShowsABlobImageAndReportsAMissingOne() throws {
        let host = SDKLabBridgeHost()
        let webView = host.webView

        let picture = UIGraphicsImageRenderer(size: CGSize(width: 6, height: 6)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 6, height: 6))
        }
        let png = try XCTUnwrap(picture.pngData())
        let taskID = UUID().uuidString
        let blob = try WebBlobStore.shared.stage(
            appID: "SDKLabBridgeHostBlobTests", taskID: taskID, data: png, fileExtension: "png", mimeType: "image/png"
        )
        defer { WebBlobStore.shared.removeTask(appID: "SDKLabBridgeHostBlobTests", taskID: taskID) }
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
        // The lab's navigation policy lets the lab site through and nothing
        // else, so the test page is loaded with the lab page's own address as
        // its base URL: the real web view, the real delegate.
        webView.loadHTMLString(html, baseURL: URL(string: "https://drel.app/lab/v1/")!)

        // WKWebView reports on the main thread: pump the run loop until the
        // page has an answer for both pictures.
        let deadline = Date().addingTimeInterval(15)
        while !(webView.title ?? "").contains("|"), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        let parts = (webView.title ?? "").split(separator: "|")
        XCTAssertEqual(parts.count, 2, "both pictures reported, title was: \(webView.title ?? "")")
        XCTAssertEqual(parts.last, "error", "an unknown token fails instead of showing nothing")
        XCTAssertGreaterThan(Int(parts.first ?? "0") ?? 0, 0, "the staged picture decoded with a real width")
        webView.stopLoading()
    }
}
