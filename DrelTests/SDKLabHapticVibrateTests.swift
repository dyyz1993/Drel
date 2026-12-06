import XCTest
import UIKit
import WebKit
@testable import Drel
@testable import WebBridgeKit

/// `haptic` and `vibrate` arguments, through the same gates the lab page hits.
///
/// The bridge delivers `callNative(action, params)` as `{ action, params, callbackId }`.
/// Before WebBridgeKit 1.5.8 both handlers read `style` / `duration` from the
/// top-level body instead, so the lab's own page always got a medium impact
/// and a single default pulse whatever it asked for.
@MainActor
final class SDKLabHapticVibrateGateTests: XCTestCase {
    private final class Reply {
        var result: Any?
    }

    private final class LabDocument: NSObject, WKNavigationDelegate {
        let finished = XCTestExpectation(description: "lab document loaded")

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            finished.fulfill()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            XCTFail("lab document failed to load: \(error.localizedDescription)")
            finished.fulfill()
        }

        func webView(_ webView: WKWebView, didFailProvisional navigation: WKNavigation!, withError error: Error) {
            XCTFail("lab document failed to load: \(error.localizedDescription)")
            finished.fulfill()
        }
    }

    /// A bridge whose document is the lab page, as `SDKLabBridgeHost` wires it.
    private func labBridge() -> (WebJavaScriptBridge, WKWebView) {
        let bridge = WebJavaScriptBridge()
        bridge.isHostOwnedDocument = SDKLabBridgeHost.LabSite.isLabURL
        let webView = WKWebView(frame: .zero)
        bridge.setWebView(webView)
        let document = LabDocument()
        webView.navigationDelegate = document
        // Inline HTML with the lab's address: no network, and the document
        // carries the URL the host vouches for.
        webView.loadHTMLString("<!doctype html><title>lab</title>", baseURL: SDKLabBridgeHost.LabSite.pageURL)
        wait(for: [document.finished], timeout: 15)
        // The lab page's tap is what supplies the gesture in production; this
        // stands in for it so the call gets past the gesture gate.
        bridge.userGestureValidationOverride = { true }
        return (bridge, webView)
    }

    /// What the page gets back for one `callNative(action, params)`.
    private func call(_ bridge: WebJavaScriptBridge, _ action: String, params: [String: Any]) -> Reply {
        let reply = Reply()
        let answered = expectation(description: "\(action) answered")
        bridge.handle(body: ["action": action, "params": params, "callbackId": "feedback-1"]) { result, _ in
            reply.result = result
            answered.fulfill()
        }
        wait(for: [answered], timeout: 15)
        return reply
    }

    private func dictionary(_ result: Any?) -> [String: Any] {
        if let response = result as? WebBridgeResponse { return response.toDictionary() }
        return (result as? [String: Any]) ?? [:]
    }

    private func data(_ result: Any?) throws -> [String: Any] {
        let reply = dictionary(result)
        XCTAssertEqual(reply["success"] as? Bool, true, "\(reply)")
        return try XCTUnwrap(reply["data"] as? [String: Any], "\(reply)")
    }

    // MARK: - The bridge envelope, which is what the lab page sends

    func testHapticStyleReachesTheHandlerFromTheLabPage() throws {
        let (bridge, webView) = labBridge()
        XCTAssertTrue(SDKLabBridgeHost.LabSite.isLabURL(webView.url), "document is \(webView.url?.absoluteString ?? "nil")")

        let receipt = try data(call(bridge, "haptic", params: ["style": "heavy"]).result)

        XCTAssertEqual(receipt["style"] as? String, "heavy")
    }

    func testVibrateDurationReachesTheHandlerFromTheLabPage() throws {
        let (bridge, _) = labBridge()

        let receipt = try data(call(bridge, "vibrate", params: ["duration": 3000]).result)

        XCTAssertEqual(receipt["duration"] as? Int, 3000)
    }

    // MARK: - The flat body, which hosts and tests hand straight to the handler

    func testFlatStyleStillReachesTheHandler() throws {
        let handler = try XCTUnwrap(WebJavaScriptBridge().getHandler(for: "haptic"))

        let receipt = try data(flatCall(handler, body: ["style": "heavy"]))

        XCTAssertEqual(receipt["style"] as? String, "heavy")
    }

    func testFlatDurationStillReachesTheHandler() throws {
        let handler = try XCTUnwrap(WebJavaScriptBridge().getHandler(for: "vibrate"))

        let receipt = try data(flatCall(handler, body: ["duration": 3000]))

        XCTAssertEqual(receipt["duration"] as? Int, 3000)
    }

    private func flatCall(_ handler: WebNativeAPI, body: [String: Any]) -> Any? {
        let reply = Reply()
        let answered = expectation(description: "\(body) answered")
        handler.handle(body: body) { result in
            reply.result = result
            answered.fulfill()
        }
        wait(for: [answered], timeout: 15)
        return reply.result
    }
}
