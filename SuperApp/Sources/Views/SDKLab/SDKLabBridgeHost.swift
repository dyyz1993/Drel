import Foundation
import os
import UIKit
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
///
/// The page is not bundled: it lives on the website under `/lab/v1/` so it
/// can be updated without an App release. That also gives the document a
/// real first-party origin, which a `file://` page never has.
@MainActor
final class SDKLabBridgeHost: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let tapHandlerName = "DrelSDKLabet"
    private static let handoffLog = OSLog(subsystem: Bundle.main.bundleIdentifier ?? "Drel", category: "app-link")

    /// Where the lab pages live. `/lab/v1/` names the page/host protocol this
    /// build speaks; a change to their message shapes ships as `/lab/v2/`.
    enum LabSite {
        static let host = "drel.app"
        /// The website serves this directory as the page; requesting the
        /// directory itself avoids depending on an `index.html` redirect.
        static let pagePath = "/lab/v1/"
        static let examplePathPrefix = "/lab/examples/"
        static let pageURL = URL(string: "https://\(host)\(pagePath)")

        /// Only the lab's own pages may drive this web view. The lab is the
        /// one place allowed to call protected actions without a registered
        /// manifest, so its address has to stay this narrow.
        static func isLabURL(_ url: URL?) -> Bool {
            guard let url, url.scheme?.lowercased() == "https", url.host?.lowercased() == host,
                  url.user == nil, url.password == nil, url.port == nil else { return false }
            // `URL.path` drops a trailing slash ("/lab/v1/"), so normalize both
            // sides before comparing; otherwise the lab cancels its own page.
            let path = normalizedPath(url.path)
            return path == normalizedPath(pagePath) || path == "/lab/v1/index.html" || path.hasPrefix(examplePathPrefix)
        }

        static func isExampleURL(_ url: URL) -> Bool {
            guard isLabURL(url) else { return false }
            return normalizedPath(url.path).hasPrefix(examplePathPrefix)
        }

        /// What the web view does with a navigation the lab page starts.
        ///
        /// The lab's own pages load in place. A `drel://` link is Drel's one
        /// external surface — the host-shaped buttons (`route`, `app-link`,
        /// `offline`) hand control to the app that way — so the web view must
        /// not load it; the caller opens it through `UIApplication`, which
        /// delivers it to `application(_:open:)` and the registered-app check
        /// (`DrelExternalAppLink` → `DrelTrustedAppLinkOpener`). Anything else
        /// is cancelled: other https origins, and every other scheme.
        static func navigationPolicy(for url: URL?) -> (policy: WKNavigationActionPolicy, opensExternally: Bool) {
            if isLabURL(url) { return (.allow, false) }
            if isDrelAppLink(url) { return (.cancel, true) }
            return (.cancel, false)
        }

        /// `drel://app?…` exactly: Drel's scheme, the `app` host, no user or
        /// password. The query is validated later by `DrelExternalAppLink`.
        static func isDrelAppLink(_ url: URL?) -> Bool {
            guard let url, url.scheme?.lowercased() == "drel", url.host?.lowercased() == "app",
                  url.user == nil, url.password == nil else { return false }
            return true
        }

        private static func normalizedPath(_ path: String) -> String {
            path.hasSuffix("/") && path != "/" ? String(path.dropLast()) : path
        }
    }

    static let loadTimeout: TimeInterval = 12
    /// A page that fails or times out is fetched again this many times
    /// before the lab gives up. One lost request on a poor network used to
    /// end the page for good until the user came back to it.
    static let loadRetries = 2
    static let loadRetryDelay: TimeInterval = 1.5

    let webView: WKWebView
    @Published private(set) var isReady = false
    @Published private(set) var loadState: LoadState = .loading
    @Published private(set) var pageVersion: String?
    var onEvent: ((SDKLabTapEvent) -> Void)?
    /// The page toggled fullscreen through the `fullscreen` action. The
    /// framework only posts a notification; a browser view controller is
    /// what normally reacts to it, so the lab answers for its own page.
    var onFullscreen: ((Bool) -> Void)?

    enum LoadState: Equatable {
        case loading
        case ready
        case offline
        case failed(String)
    }

    private let bridge: WebJavaScriptBridge
    private var gestureInterceptor: WebGestureInterceptor?
    private var loadTimer: Timer?
    private var finishedLoading = false
    private var retriesLeft = SDKLabBridgeHost.loadRetries
    /// The navigation of the attempt in flight; a failure that belongs to an
    /// earlier attempt (its timer fired and it was replaced) is ignored.
    private var currentNavigation: WKNavigation?
    /// The call the page should be armed with. Kept here because `prepare`
    /// can run before the page has loaded: `window.drelLab` does not exist
    /// yet, so the script is a no-op and the call has to be replayed on
    /// `ready`.
    private var pendingCall: (action: String, parametersJSON: String, label: String, contextJSON: String)?
    private var pendingEnabled: Bool?
    /// The layout of the last `prepare`, for the replay after a reload.
    private var pendingLayout: SDKLabPresentation = .action
    private var fullscreenObserver: NSObjectProtocol?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        // The lab page is a Drel web container like any other: it must see
        // the same `window.DrelRuntime` and user agent the runtime contract
        // installs, otherwise the `runtime` entry reads an empty object.
        DrelWebRuntimeContract.install(on: configuration)
        // `pickImage` and `captureScreenshot` hand the page a `wbk-blob://`
        // address. This configuration is built here, so the handler has to be
        // registered here too — the example panel under
        // `DrelHostPageViewController` does the same. Without it the card drew
        // a grey box where the picture belonged (post-deploy check of #100).
        configuration.setURLSchemeHandler(WebBlobURLSchemeHandler(), forURLScheme: WebBlobURLSchemeHandler.scheme)
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        bridge = WebBridgePool.shared.acquireBridge()
        super.init()
        // The lab page is the host's own page: it has no gateway-registered
        // signed manifest, so the host vouches for the current document
        // instead of a manifest declaration. Evaluated on every call against
        // the live URL; the gesture gate, the host action allowlist and every
        // grant-based consent panel stay in force.
        bridge.isHostOwnedDocument = { LabSite.isLabURL($0) }
        configuration.userContentController.add(bridge, name: "barkBridge")
        configuration.userContentController.add(self, name: Self.tapHandlerName)
        bridge.setWebView(webView)
        // `object: webView`: only this host's own page toggles the lab.
        fullscreenObserver = NotificationCenter.default.addObserver(
            forName: .webBridgeKitFullscreenChanged, object: webView, queue: .main
        ) { [weak self] note in
            guard let enabled = note.userInfo?["enabled"] as? Bool else { return }
            MainActor.assumeIsolated { self?.onFullscreen?(enabled) }
        }
        if let gestureHandler = bridge.getHandler(for: "gesture") as? WebGestureHandler {
            gestureHandler.setCurrentWebView(webView)
            gestureInterceptor = WebGestureInterceptor(webView: webView, gestureHandler: gestureHandler)
        }
        webView.navigationDelegate = self
        load()
    }

    deinit {
        loadTimer?.invalidate()
        if let fullscreenObserver {
            NotificationCenter.default.removeObserver(fullscreenObserver)
        }
        // WKUserContentController retains handlers strongly.
        DispatchQueue.main.async { [webView] in
            let controller = webView.configuration.userContentController
            controller.removeScriptMessageHandler(forName: Self.tapHandlerName)
            controller.removeScriptMessageHandler(forName: "barkBridge")
        }
    }

    /// Loads (or reloads) the lab page, bypassing the cache so an update on
    /// the website shows up on the next visit. An explicit load gets the
    /// full retry budget again.
    func load() {
        retriesLeft = SDKLabBridgeHost.loadRetries
        loadPage()
    }

    private func loadPage() {
        guard let pageURL = LabSite.pageURL else {
            loadState = .failed(L10n.tr("web_access.invalid_url"))
            return
        }
        var request = URLRequest(url: pageURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        loadTimer?.invalidate()
        finishedLoading = false
        isReady = false
        pageVersion = nil
        loadState = .loading
        loadTimer = Timer.scheduledTimer(withTimeInterval: Self.loadTimeout, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.finishedLoading else { return }
                self.gaveUp(.offline, "体验室页面未能加载，请检查网络后重试")
            }
        }
        currentNavigation = webView.load(request)
    }

    /// The attempt in flight is over without a page. Unless the budget is
    /// spent, fetch again after a short pause; the page stays `loading`
    /// meanwhile so nothing shows a failure that the next try may undo.
    private func gaveUp(_ state: LoadState, _ message: String) {
        finishedLoading = true
        currentNavigation = nil
        webView.stopLoading()
        guard retriesLeft > 0 else {
            loadState = state
            onEvent?(Self.labError(message))
            return
        }
        retriesLeft -= 1
        loadState = .loading
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.loadRetryDelay) { [weak self] in
            self?.loadPage()
        }
    }

    /// Arms the page with the next call; the user still has to tap it.
    /// Safe to call at any time: before the page is ready the call is kept
    /// and replayed when the page reports `ready`.
    ///
    /// `layout` tells the page which shape to draw (see
    /// `SDKLabPresentation`) and how tall the web view should be, so a video
    /// can show a picture and a sensor can draw its stream. `contextJSON`
    /// carries host-provided values (the device's own push key, the
    /// registered apps) that the page must not ask the user to type.
    func prepare(
        action: String,
        parametersJSON: String,
        label: String,
        layout: SDKLabPresentation,
        contextJSON: String
    ) {
        pendingCall = (action, parametersJSON, label, contextJSON)
        pendingLayout = layout
        let script = "window.drelLab && window.drelLab.prepare(\(Self.jsString(action)), \(Self.jsString(parametersJSON)), \(Self.jsString(label)), \(Self.jsString(layout.rawValue)), \(Self.jsString(contextJSON)))"
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    func setEnabled(_ enabled: Bool) {
        pendingEnabled = enabled
        webView.evaluateJavaScript("window.drelLab && window.drelLab.setEnabled(\(enabled))", completionHandler: nil)
    }

    /// Re-arms the page after a (re)load with whatever the view model asked
    /// for last, so a `prepare` that raced the page load is not lost.
    private func replayPendingCall() {
        guard let call = pendingCall else { return }
        let script = "window.drelLab && window.drelLab.prepare(\(Self.jsString(call.action)), \(Self.jsString(call.parametersJSON)), \(Self.jsString(call.label)), \(Self.jsString(pendingLayout.rawValue)), \(Self.jsString(call.contextJSON)))"
        webView.evaluateJavaScript(script, completionHandler: nil)
        if let enabled = pendingEnabled {
            webView.evaluateJavaScript("window.drelLab && window.drelLab.setEnabled(\(enabled))", completionHandler: nil)
        }
    }

    private static func labError(_ message: String) -> SDKLabTapEvent {
        let payload = (try? JSONSerialization.data(withJSONObject: ["error": message])).map { String(decoding: $0, as: UTF8.self) }
            ?? "{\"error\":\"lab failed\"}"
        return SDKLabTapEvent(kind: .error, action: "lab", payload: payload, durationMs: nil, pageTruncated: false, originalChars: 0)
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
        if kind == .ready {
            loadTimer?.invalidate()
            finishedLoading = true
            isReady = true
            loadState = .ready
            pageVersion = body["pageVersion"] as? String
            replayPendingCall()
        }
        onEvent?(event)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        let verdict = LabSite.navigationPolicy(for: navigationAction.request.url)
        // `WKNavigationDelegate` callbacks run on the main thread; the class
        // is `@MainActor`, and `UIApplication` must be used from it.
        if verdict.opensExternally, let url = navigationAction.request.url {
            // App ids and routes are not secrets; the query never carries a key.
            os_log("lab page hands over %{public}@", log: Self.handoffLog, type: .default, url.absoluteString)
            UIApplication.shared.open(url, options: [:]) { opened in
                if !opened {
                    os_log("UIApplication.open refused %{public}@", log: Self.handoffLog, type: .error, url.absoluteString)
                }
            }
        }
        decisionHandler(verdict.policy)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        navigationFailed(error, navigation: navigation)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        navigationFailed(error, navigation: navigation)
    }

    private func navigationFailed(_ error: Error, navigation: WKNavigation?) {
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        // A failure of an attempt that was already replaced (its timer fired)
        // says nothing about the one in flight.
        guard navigation == nil || navigation === currentNavigation else { return }
        loadTimer?.invalidate()
        isReady = false
        gaveUp(.failed(error.localizedDescription), error.localizedDescription)
    }

    private static func jsString(_ value: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [value])) ?? Data("[\"\"]".utf8)
        let text = String(decoding: data, as: UTF8.self)
        return String(text.dropFirst().dropLast())
    }
}
