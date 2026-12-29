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
    private enum ReplyError: Error {
        case unanswered(String, XCTWaiter.Result)
    }

    private final class Reply {
        var result: Any?
    }

    private func labPage() async throws -> SDKLabTestPage {
        let page = try await SDKLabTestPage.load()
        // The lab page's tap supplies the gesture in production.
        page.bridge.userGestureValidationOverride = { true }
        return page
    }

    /// What the page gets back for one `callNative(action, params)`.
    private func call(
        _ bridge: WebJavaScriptBridge,
        _ action: String,
        params: [String: Any]
    ) async throws -> Reply {
        let reply = Reply()
        let answered = expectation(description: "\(action) answered")
        bridge.handle(body: ["action": action, "params": params, "callbackId": "feedback-1"]) { result, _ in
            reply.result = result
            answered.fulfill()
        }
        // Let the main actor deliver the bridge reply while the Lab page is alive.
        let status = await XCTWaiter.fulfillment(of: [answered], timeout: 15)
        guard status == .completed else {
            throw ReplyError.unanswered(action, status)
        }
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

    func testHapticStyleReachesTheHandlerFromTheLabPage() async throws {
        let page = try await labPage()
        defer { page.close() }
        let bridge = page.bridge
        let webView = page.webView
        XCTAssertTrue(SDKLabBridgeHost.LabSite.isLabURL(webView.url), "document is \(webView.url?.absoluteString ?? "nil")")

        let reply = try await call(bridge, "haptic", params: ["style": "heavy"])
        let receipt = try data(reply.result)

        XCTAssertEqual(receipt["style"] as? String, "heavy")
    }

    func testVibrateDurationReachesTheHandlerFromTheLabPage() async throws {
        let page = try await labPage()
        defer { page.close() }
        let bridge = page.bridge

        let reply = try await call(bridge, "vibrate", params: ["duration": 3000])
        let receipt = try data(reply.result)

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
