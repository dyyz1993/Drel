import XCTest
import WebBridgeKit
import WebKit
@testable import Drel

private extension SDKLabSupport {
    var isShippedAvailable: Bool {
        if case .available = self { return true }
        return false
    }
}

/// What the lab shows for `bluetooth`: its shape, the catalogue text, and the
/// verdict that stands in for the live one.
@MainActor
final class SDKLabBluetoothTests: XCTestCase {
    private func bluetooth() throws -> SDKLabInterface {
        try XCTUnwrap(SDKLabCatalog.interfaces().first { $0.id == "bluetooth" })
    }

    // MARK: - The shape

    func testBluetoothHasItsOwnShape() throws {
        XCTAssertEqual(SDKLabPresentation.byInterface["bluetooth"], .bluetooth)
        XCTAssertEqual(try bluetooth().presentation, .bluetooth)
        // The lab page keys its shapes by this name; a mismatch falls back
        // to the plain button without a word of warning.
        XCTAssertEqual(SDKLabPresentation.bluetooth.rawValue, "bluetooth")
    }

    func testBluetoothShapeCarriesTheScanControls() {
        let shape = SDKLabPresentation.bluetooth
        XCTAssertEqual(shape.cardTitle, "附近蓝牙设备")
        XCTAssertEqual(shape.accessibilityLabel, "扫描附近蓝牙设备")
        XCTAssertEqual(shape.pageHeight, 300)
        // The card lists the devices found, so it needs more than a button,
        // but not as much room as a video.
        XCTAssertGreaterThan(shape.pageHeight, SDKLabPresentation.action.pageHeight)
        XCTAssertLessThan(shape.pageHeight, SDKLabPresentation.video.pageHeight)
        XCTAssertFalse(shape.showsParameterForm, "the page draws its own scan button")
    }

    // MARK: - The catalogue text

    func testCatalogueDescribesTheScanContract() throws {
        let interface = try bluetooth()
        let action = try XCTUnwrap(interface.parameters.first { $0.name == "action" })
        XCTAssertTrue(action.required)
        XCTAssertEqual(Set(action.options ?? []), ["getState", "startScan", "stopScan"])
        XCTAssertEqual(interface.demo, "bluetoothState")
        XCTAssertTrue(interface.summary.contains("扫描"))
        XCTAssertTrue(interface.returns.contains("data.available"))
        XCTAssertTrue(interface.returns.contains("onBluetoothDeviceFound"))
        XCTAssertEqual(Set(interface.outputParameters.map(\.name)), ["available", "state"])
        XCTAssertFalse(interface.hostSupport.contains("未开放"))
        XCTAssertFalse(interface.support.label.contains("未开放"))
    }

    func testDefaultCallReadsTheAdapterState() throws {
        XCTAssertEqual(try bluetooth().sampleParametersJSON, #"{"action":"getState"}"#)
    }

    /// The lab used to borrow `wifi` because the framework's catalog had no
    /// bluetooth glyph; WebBridgeKit 1.5.8 added it.
    func testCatalogueNamesTheBluetoothGlyph() throws {
        XCTAssertEqual(SDKLabCatalog.icons["bluetooth"], "bluetooth")
        let bluetooth = try XCTUnwrap(UIImage(lucideId: "bluetooth"))
        let wifi = try XCTUnwrap(UIImage(lucideId: "wifi"))
        XCTAssertNotEqual(bluetooth.pngData(), wifi.pngData())
    }

    func testShippedVerdictAgreesWithTheLiveAllowlist() throws {
        // `getCapabilities` never reports `bluetooth`, so what the directory
        // shows is the catalogue value alone: it has to say what a call does.
        let allowed = WebBridgeHostCapabilityPolicy.nativeActionAllowlist?.contains("bluetooth") ?? true
        XCTAssertEqual(SDKLabCatalog.bluetoothSupport.isShippedAvailable, allowed)
        XCTAssertEqual(try bluetooth().support, SDKLabCatalog.bluetoothSupport)
    }

    // MARK: - The allowlist helper

    func testAllowlistHelperSpeaksOnlyForOptedInBuilds() {
        let original = WebBridgeHostCapabilityPolicy.nativeActionAllowlist
        defer { WebBridgeHostCapabilityPolicy.nativeActionAllowlist = original }
        WebBridgeHostCapabilityPolicy.nativeActionAllowlist = ["haptic"]
        DrelBluetoothAction.allowlistIfEnabled()
        let inserted = WebBridgeHostCapabilityPolicy.nativeActionAllowlist?.contains("bluetooth") == true
        #if DREL_183_BLUETOOTH
        XCTAssertTrue(inserted)
        #else
        XCTAssertFalse(inserted, "a build without DREL_183_BLUETOOTH must not open bluetooth")
        #endif
        XCTAssertEqual(WebBridgeHostCapabilityPolicy.nativeActionAllowlist?.isSuperset(of: ["haptic"]), true,
                       "the helper adds to the list; it never replaces it")
        // Without a managed-action list there is nothing to add to.
        WebBridgeHostCapabilityPolicy.nativeActionAllowlist = nil
        DrelBluetoothAction.allowlistIfEnabled()
        XCTAssertNil(WebBridgeHostCapabilityPolicy.nativeActionAllowlist)
    }
}

/// The call itself, through the same gates the lab page hits.
@MainActor
final class SDKLabBluetoothGateTests: XCTestCase {
    private final class Reply {
        var result: Any?
        var callbackID: String?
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

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            XCTFail("lab document failed to load: \(error.localizedDescription)")
            finished.fulfill()
        }
    }

    /// Receives what the page's `receiveEvent` is handed.
    private final class EventSink: NSObject, WKScriptMessageHandler {
        let arrived = XCTestExpectation(description: "a Bluetooth event reaches the page")
        private var fulfilled = false
        private(set) var events: [[String: Any]] = []

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            events.append(body)
            if !fulfilled {
                fulfilled = true
                arrived.fulfill()
            }
        }
    }

    /// The page hands every native event to the test instead of dispatching
    /// the `bark_…` CustomEvent the real page uses.
    private static let forwardingDocument = """
    <!doctype html><title>lab</title><script>
    window.BarkBridge = { receiveEvent: function (name, data) {
      window.webkit.messageHandlers.labEvents.postMessage({ event: name, data: data });
    } };
    </script>
    """

    /// A bridge whose document is the lab page, as `SDKLabBridgeHost` wires it.
    private func labBridge(document html: String = "<!doctype html><title>lab</title>",
                           sink: EventSink? = nil) -> (WebJavaScriptBridge, WKWebView, LabDocument) {
        let bridge = WebJavaScriptBridge()
        bridge.isHostOwnedDocument = SDKLabBridgeHost.LabSite.isLabURL
        let configuration = WKWebViewConfiguration()
        if let sink { configuration.userContentController.add(sink, name: "labEvents") }
        let webView = WKWebView(frame: .zero, configuration: configuration)
        bridge.setWebView(webView)
        let document = LabDocument()
        webView.navigationDelegate = document
        // Inline HTML with the lab's address: no network, and the document
        // carries the URL the host vouches for.
        webView.loadHTMLString(html, baseURL: SDKLabBridgeHost.LabSite.pageURL)
        return (bridge, webView, document)
    }

    private func call(_ bridge: WebJavaScriptBridge, action: String) -> Reply {
        let reply = Reply()
        let answered = expectation(description: "\(action) answered")
        bridge.handle(body: ["action": "bluetooth", "params": ["action": action], "callbackId": "bt-1"]) { result, callbackID in
            reply.result = result
            reply.callbackID = callbackID
            answered.fulfill()
        }
        wait(for: [answered], timeout: 15)
        return reply
    }

    private func dictionary(_ result: Any?) -> [String: Any] {
        if let response = result as? WebBridgeResponse { return response.toDictionary() }
        return (result as? [String: Any]) ?? [:]
    }

    /// The Simulator has no Bluetooth hardware, so the answer is a refusal to
    /// scan rather than a scan — but it comes from the handler, which proves
    /// the allowlist and the Bluetooth authorization let the call through.
    func testGetStateReachesTheHandlerFromTheLabPage() throws {
        let (bridge, webView, document) = labBridge()
        wait(for: [document.finished], timeout: 15)
        XCTAssertTrue(SDKLabBridgeHost.LabSite.isLabURL(webView.url), "document is \(webView.url?.absoluteString ?? "nil")")
        let reply = dictionary(call(bridge, action: "getState").result)
        print("SDKLabBluetoothGateTests getState → \(reply)")
        XCTAssertEqual(reply["success"] as? Bool, true)
        let data = try XCTUnwrap(reply["data"] as? [String: Any])
        XCTAssertEqual(Set(data.keys), ["available", "state"])
        XCTAssertEqual(data["available"] as? Bool, false)
        // "unsupported" once CoreBluetooth has reported in, "unknown" in the
        // moment before that; both are the handler answering.
        let state = try XCTUnwrap(data["state"] as? String)
        XCTAssertTrue(["unknown", "unsupported"].contains(state), "unexpected state \(state)")
    }

    /// Creating the manager is what makes CoreBluetooth report the adapter
    /// state, and the handler turns that into `onBluetoothStateChange`. The
    /// Simulator has no Bluetooth hardware, so the state is never powered on.
    func testTheAdapterStateEventFollowsTheFirstCall() throws {
        let sink = EventSink()
        let (bridge, _, document) = labBridge(document: Self.forwardingDocument, sink: sink)
        wait(for: [document.finished], timeout: 15)
        let reply = dictionary(call(bridge, action: "getState").result)
        XCTAssertEqual(reply["success"] as? Bool, true)
        wait(for: [sink.arrived], timeout: 10)
        let event = try XCTUnwrap(sink.events.first)
        print("SDKLabBluetoothGateTests first event → \(event)")
        XCTAssertEqual(event["event"] as? String, "onBluetoothStateChange")
        let state = try XCTUnwrap((event["data"] as? [String: Any])?["state"] as? Int)
        XCTAssertTrue((0...5).contains(state), "CBManagerState is 0–5, got \(state)")
        XCTAssertNotEqual(state, 5, "the Simulator has no Bluetooth hardware")
    }

    func testStopScanIsAlwaysAnswered() throws {
        let (bridge, _, document) = labBridge()
        wait(for: [document.finished], timeout: 15)
        let reply = dictionary(call(bridge, action: "stopScan").result)
        XCTAssertEqual(reply["success"] as? Bool, true)
        XCTAssertEqual((reply["data"] as? [String: Any])?["status"] as? String, "stopped")
    }

    /// A build whose managed-action list leaves `bluetooth` out answers 403
    /// before the handler runs — the Store builds before build 183.
    func testAnAllowlistWithoutBluetoothAnswersBeforeTheHandler() {
        let original = WebBridgeHostCapabilityPolicy.nativeActionAllowlist
        defer { WebBridgeHostCapabilityPolicy.nativeActionAllowlist = original }
        WebBridgeHostCapabilityPolicy.nativeActionAllowlist = ["haptic"]
        let bridge = WebJavaScriptBridge()
        let reply = dictionary(call(bridge, action: "getState").result)
        XCTAssertEqual(reply["success"] as? Bool, false)
        XCTAssertEqual(reply["error"] as? String, "Action is not enabled by the host policy")
        XCTAssertEqual(reply["code"] as? Int, 403)
    }
}
