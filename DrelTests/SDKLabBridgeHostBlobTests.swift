import XCTest
import UIKit
import WebKit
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
    func testTheLabWebViewShowsABlobImageAndReportsAMissingOne() async throws {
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
        let result = ImageResult()
        let controller = webView.configuration.userContentController
        controller.add(result, name: "blobImages")
        defer {
            controller.removeScriptMessageHandler(forName: "blobImages")
            webView.stopLoading()
            withExtendedLifetime(host) {}
        }

        let html = """
        <!doctype html><html><head><script>
        function report(key, value) {
          window.webkit.messageHandlers.blobImages.postMessage({key, value});
        }
        </script></head><body>
        <img src="\(WebBlobStore.shared.url(for: blob))"
             onload="report('real', this.naturalWidth)" onerror="report('real', 'error')">
        <img src="wbk-blob://00000000000000000000000000000000/missing.png"
             onload="report('missing', this.naturalWidth)" onerror="report('missing', 'error')">
        </body></html>
        """
        // Keep the lab's own navigation policy and scheme handler installed.
        let baseURL = try XCTUnwrap(SDKLabBridgeHost.LabSite.pageURL)
        _ = try XCTUnwrap(webView.loadHTMLString(html, baseURL: baseURL))
        await fulfillment(of: [result.real, result.missing], timeout: 30)
        XCTAssertGreaterThan(result.width ?? 0, 0, "the staged picture decoded with a real width")
        XCTAssertEqual(result.failure, "error", "an unknown token must fail")
    }

    @MainActor
    private final class ImageResult: NSObject, WKScriptMessageHandler {
        let real = XCTestExpectation(description: "staged image reported")
        let missing = XCTestExpectation(description: "unknown token reported")
        private(set) var width: Int?
        private(set) var failure: String?

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any] else { return }
            switch body["key"] as? String {
            case "real":
                width = body["value"] as? Int
                real.fulfill()
            case "missing":
                failure = body["value"] as? String
                missing.fulfill()
            default:
                XCTFail("Unexpected image result")
            }
        }
    }
}
