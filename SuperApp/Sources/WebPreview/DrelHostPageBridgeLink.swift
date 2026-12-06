import UIKit
import WebKit
import WebBridgeKit

/// Wires one host-owned page to the real WebJavaScriptBridge, and undoes it.
///
/// Same rules as the lab page: the host vouches for the current document on
/// every call (`isHostOwnedDocument`), so the gesture gate, the action
/// allowlist and every consent panel stay in force. The page gets no manifest
/// and no extra capability.
@MainActor
final class DrelHostPageBridgeLink {
    static let bridgeHandlerName = "barkBridge"

    private let webView: WKWebView
    private let bridge: WebJavaScriptBridge
    private var gestureInterceptor: WebGestureInterceptor?
    /// The page's bridge, for telling it something the host did.
    var javascriptBridge: WebJavaScriptBridge { bridge }
    /// Observes the teardown so a test can prove a close stops the streams.
    var onStreamsStopped: (() -> Void)?
    var onRecycled: (() -> Void)?

    init(webView: WKWebView, isHostOwnedDocument: @escaping (URL) -> Bool) {
        self.webView = webView
        let bridge = WebBridgePool.shared.acquireBridge()
        self.bridge = bridge
        bridge.isHostOwnedDocument = isHostOwnedDocument
        webView.configuration.userContentController.add(bridge, name: Self.bridgeHandlerName)
        bridge.setWebView(webView)
        if let gestureHandler = bridge.getHandler(for: "gesture") as? WebGestureHandler {
            gestureHandler.setCurrentWebView(webView)
            gestureInterceptor = WebGestureInterceptor(webView: webView, gestureHandler: gestureHandler)
        }
    }

    /// Stops every stream the page may have left running, then hands the
    /// bridge back. The bridge's session-end hook only stops audio when no
    /// managed app is set, so a gyroscope the example forgot to stop would
    /// keep sampling; the streams are stopped explicitly first.
    func stopStreamsAndRecycle() {
        if let sensors = bridge.getHandler(for: "sensors") {
            sensors.handle(body: ["params": ["action": "stopGyroscope"]]) { _ in }
            sensors.handle(body: ["params": ["action": "stopAccelerometer"]]) { _ in }
        }
        if let audio = bridge.getHandler(for: "audioLevel") {
            audio.handle(body: ["params": ["action": "stop"]]) { _ in }
        }
        onStreamsStopped?()
        // WKUserContentController retains script handlers strongly.
        webView.configuration.userContentController.removeScriptMessageHandler(forName: Self.bridgeHandlerName)
        WebBridgePool.shared.recycleBridge(bridge)
        onRecycled?()
    }
}
