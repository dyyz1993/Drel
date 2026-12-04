import Foundation
import WebKit
import WebBridgeKit

/// A tap event forwarded from the lab page. The payload is the raw JSON the
/// page sent or received; the log store sanitizes and truncates it.
struct SDKLabTapEvent: Equatable {
    enum Kind: String { case ready, request, response, error }
    let kind: Kind
    let action: String
    let payload: String
    let durationMs: Int?
    let pageTruncated: Bool
    let originalChars: Int
}

/// Hosts the lab page in a WKWebView wired to the real WebJavaScriptBridge,
/// so calls go through the same allowlist, gesture and permission gates a
/// page hits. The web view itself renders only the "调用" button.
@MainActor
final class SDKLabBridgeHost: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let tapHandlerName = "DrelSDKLabet"
    /// The bundled page is loaded under a first-party origin: a `file://`
    /// document has no canonical origin, so the bridge would refuse every
    /// protected call made from it.
    static let pageOrigin = URL(string: "https://sdk-lab.drel.app/index.html")!

    let webView: WKWebView
    @Published private(set) var isReady = false
    var onEvent: ((SDKLabTapEvent) -> Void)?

    private let bridge: WebJavaScriptBridge
    private var gestureInterceptor: WebGestureInterceptor?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        bridge = WebBridgePool.shared.acquireBridge()
        super.init()
        configuration.userContentController.add(bridge, name: "barkBridge")
        configuration.userContentController.add(self, name: Self.tapHandlerName)
        bridge.setWebView(webView)
        if let gestureHandler = bridge.getHandler(for: "gesture") as? WebGestureHandler {
            gestureHandler.setCurrentWebView(webView)
            gestureInterceptor = WebGestureInterceptor(webView: webView, gestureHandler: gestureHandler)
        }
        webView.navigationDelegate = self
        if let page = Bundle.main.url(forResource: "sdk-lab", withExtension: "html"),
           let html = try? String(contentsOf: page, encoding: .utf8) {
            webView.loadHTMLString(html, baseURL: Self.pageOrigin)
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        decisionHandler(navigationAction.request.url?.host == Self.pageOrigin.host ? .allow : .cancel)
    }

    deinit {
        // WKUserContentController retains handlers strongly.
        webView.configuration.userContentController.removeScriptMessageHandler(forName: Self.tapHandlerName)
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "barkBridge")
    }

    /// Arms the page button with the next call; the user still has to tap it.
    func prepare(action: String, parametersJSON: String, label: String) {
        let script = "window.drelLab && window.drelLab.prepare(\(Self.jsString(action)), \(Self.jsString(parametersJSON)), \(Self.jsString(label)))"
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    func setEnabled(_ enabled: Bool) {
        webView.evaluateJavaScript("window.drelLab && window.drelLab.setEnabled(\(enabled))", completionHandler: nil)
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard message.name == Self.tapHandlerName,
              let body = message.body as? [String: Any],
              let kindRaw = body["kind"] as? String,
              let kind = SDKLabTapEvent.Kind(rawValue: kindRaw) else { return }
        let event = SDKLabTapEvent(
            kind: kind,
            action: body["action"] as? String ?? "",
            payload: body["payload"] as? String ?? "null",
            durationMs: body["durationMs"] as? Int,
            pageTruncated: body["pageTruncated"] as? Bool ?? false,
            originalChars: body["originalChars"] as? Int ?? 0
        )
        if kind == .ready { isReady = true }
        onEvent?(event)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        onEvent?(SDKLabTapEvent(kind: .error, action: "lab", payload: "{\"error\":\"\(error.localizedDescription)\"}",
                                durationMs: nil, pageTruncated: false, originalChars: 0))
    }

    private static func jsString(_ value: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [value])) ?? Data("[\"\"]".utf8)
        let text = String(decoding: data, as: UTF8.self)
        return String(text.dropFirst().dropLast())
    }
}
