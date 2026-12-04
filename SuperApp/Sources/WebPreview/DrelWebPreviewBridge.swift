import UIKit
import WebKit
import WebBridgeKit

final class DrelWebPreviewHostExtension: NSObject, WebBrowserHostExtension {
    #if DEBUG && DREL_ISOLATED_PREVIEW_TEST
    @MainActor
    static func installIsolatedQA(on webView: WKWebView) {
        DrelWebPreviewBridge.installIsolatedQA(on: webView)
    }
    #endif
    private let gatewayIdentity: String
    private let verifiedEntry: URL?

    init(gatewayIdentity: String, verifiedEntry: URL?) {
        self.gatewayIdentity = gatewayIdentity
        self.verifiedEntry = verifiedEntry
    }

    func install(on webView: WKWebView, bridge: WebJavaScriptBridge) {
        // WebBrowserHostExtension predates Swift's UIKit actor annotations.
        // Its browser construction and WebView setup are on the main thread.
        MainActor.assumeIsolated {
            DrelWebPreviewBridge.install(on: webView, gatewayIdentity: gatewayIdentity, verifiedEntry: verifiedEntry)
        }
    }
}

@MainActor
private final class DrelWebPreviewBridge: NSObject, WKScriptMessageHandlerWithReply {
    typealias Reply = (Any?, String?) -> Void

    private static let name = "DrelWebPreview"
    private static let gestureName = "DrelWebPreviewGesture"
    private static let gestureWorld = WKContentWorld.world(name: "DrelWebPreviewGestures")
    private static let protocolVersion = 1
    private static let gestureScript = """
    document.addEventListener('click', (event) => {
      if (!event.isTrusted) return;
      if (event.target instanceof Element && event.target.closest('[data-drel-web-preview]')) {
        window.webkit.messageHandlers.DrelWebPreviewGesture.postMessage(null).catch(() => {});
      }
    }, true);
    """

    private final class Session {
        let id = UUID().uuidString
        let started = ProcessInfo.processInfo.systemUptime
        weak var controller: DrelWebPreviewViewController?
        var ready: [String: Any]?
        var terminal: [String: Any]?
        var waitReady: [Reply] = []
        var waitClosed: [Reply] = []
    }

    private weak var parent: WKWebView?
    private let gatewayIdentity: String
    private let verifiedEntry: URL?
    private var lastGesture: TimeInterval?
    private var session: Session?
    #if DEBUG && DREL_ISOLATED_PREVIEW_TEST
    private var isolatedQA = false
    private var lastGestureWallClockMs: Int?
    static func installIsolatedQA(on webView: WKWebView) {
        let bridge = Self(parent: webView, gatewayIdentity: "", verifiedEntry: nil)
        bridge.isolatedQA = true
        bridge.installHandlers(on: webView)
    }

    private func qaLog(_ event: String, _ fields: [String: Any] = [:]) {
        DrelWebPreviewViewController.DrelQATiming.log(event, fields)
    }
    #endif

    private init(parent: WKWebView, gatewayIdentity: String, verifiedEntry: URL?) {
        self.parent = parent
        self.gatewayIdentity = gatewayIdentity
        self.verifiedEntry = verifiedEntry
    }

    static func install(on webView: WKWebView, gatewayIdentity: String, verifiedEntry: URL?) {
        let bridge = Self(parent: webView, gatewayIdentity: gatewayIdentity, verifiedEntry: verifiedEntry)
        bridge.installHandlers(on: webView)
    }

    private func installHandlers(on webView: WKWebView) {
        let scripts = webView.configuration.userContentController
        scripts.removeScriptMessageHandler(forName: Self.name, contentWorld: .page)
        scripts.removeScriptMessageHandler(forName: Self.gestureName, contentWorld: Self.gestureWorld)
        scripts.addScriptMessageHandler(self, contentWorld: .page, name: Self.name)
        scripts.addScriptMessageHandler(self, contentWorld: Self.gestureWorld, name: Self.gestureName)
        if !scripts.userScripts.contains(where: { $0.source == Self.gestureScript }) {
            scripts.addUserScript(WKUserScript(
                source: Self.gestureScript,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true,
                in: Self.gestureWorld
            ))
        }
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler reply: @escaping Reply
    ) {
        guard let parent, message.webView === parent, message.frameInfo.isMainFrame,
              let document = message.frameInfo.request.url,
              DrelWebPreviewPolicy.allowsSource(document, verifiedEntry: verifiedEntry) else {
            reply(["status": "unavailable"], nil)
            return
        }
        #if DEBUG && DREL_ISOLATED_PREVIEW_TEST
        if !isolatedQA {
            guard hasManagedTrust() else { reply(["status": "unavailable"], nil); return }
        }
        #else
        guard hasManagedTrust() else { reply(["status": "unavailable"], nil); return }
        #endif

        if message.name == Self.gestureName {
            lastGesture = ProcessInfo.processInfo.systemUptime
            #if DEBUG && DREL_ISOLATED_PREVIEW_TEST
            lastGestureWallClockMs = Int(Date().timeIntervalSince1970 * 1000)
            #endif
            reply(true, nil)
            return
        }
        guard let body = message.body as? [String: Any], let action = body["action"] as? String else {
            reply(["status": "blocked"], nil)
            return
        }

        switch action {
        case "capabilities":
            reply([
                "available": true,
                "protocolVersion": Self.protocolVersion,
                "presentations": DrelWebPreviewViewController.Presentation.allCases.map(\.rawValue),
                "hostVersion": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                "hostBuild": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
            ], nil)
        case "open":
            open(body, from: parent, reply: reply)
        case "ready", "closed", "close":
            resolve(action, body: body, reply: reply)
        default:
            reply(["status": "blocked"], nil)
        }
    }

    private func hasManagedTrust() -> Bool {
        let runtime = HTMLAppRuntimeCenter.shared
        guard runtime.gatewayIdentity == gatewayIdentity,
              let manifest = runtime.trustRegistry.manifest(for: DrelWebPreviewPolicy.appID),
              let start = URL(string: manifest.startURL) else { return false }
        return HTMLAppOrigin.canonicalOrigin(forDocumentURL: start) == DrelWebPreviewPolicy.sourceOrigin
    }

    private func open(_ body: [String: Any], from parent: WKWebView, reply: @escaping Reply) {
        guard body["protocolVersion"] as? Int == Self.protocolVersion else {
            reply(["status": "unavailable"], nil)
            return
        }
        guard session == nil || session?.terminal != nil else {
            reply(["status": "busy"], nil)
            return
        }
        guard let gesture = lastGesture,
              ProcessInfo.processInfo.systemUptime - gesture <= 10 else {
            reply(["status": "gestureRequired"], nil)
            return
        }
        lastGesture = nil
        guard let raw = body["url"] as? String, let grant = DrelWebPreviewPolicy.grantURL(raw),
              let style = body["presentation"] as? String,
              let presentation = DrelWebPreviewViewController.Presentation(rawValue: style) else {
            reply(["status": "blocked"], nil)
            return
        }
        var responder: UIResponder? = parent.next
        while responder != nil && !(responder is UIViewController) {
            responder = responder?.next
        }
        guard let presenter = responder as? UIViewController, presenter.viewIfLoaded?.window != nil,
              presenter.presentedViewController == nil else {
            reply(["status": "unavailable"], nil)
            return
        }

        let current = Session()
        let identifier = current.id
        let preview = DrelWebPreviewViewController(
            grant: grant,
            title: String((body["title"] as? String ?? "").prefix(120)),
            presentation: presentation,
            onReady: { [weak self] in self?.ready(identifier) },
            onDismiss: { [weak self] failed in self?.closed(identifier, failed: failed) }
        )
        current.controller = preview
        session = current
        #if DEBUG && DREL_ISOLATED_PREVIEW_TEST
        qaLog("open", [
            "presentation": presentation.rawValue,
            "tapMs": lastGestureWallClockMs ?? -1
        ])
        #endif
        presenter.present(preview, animated: !UIAccessibility.isReduceMotionEnabled) {
            preview.didPresent()
        }
        reply(["status": "opened", "sessionId": identifier], nil)
    }

    private func resolve(_ action: String, body: [String: Any], reply: @escaping Reply) {
        guard let session, body["sessionId"] as? String == session.id else {
            reply(["status": "unavailable"], nil)
            return
        }
        if action == "ready" {
            if let result = session.ready ?? session.terminal { reply(result, nil) }
            else { session.waitReady.append(reply) }
            return
        }
        if let result = session.terminal {
            reply(result, nil)
            return
        }
        session.waitClosed.append(reply)
        if action == "close" { session.controller?.closePreview() }
    }

    private func ready(_ id: String) {
        guard let session, session.id == id, session.ready == nil, session.terminal == nil else { return }
        let milliseconds = (ProcessInfo.processInfo.systemUptime - session.started) * 1000
        let result: [String: Any] = ["status": "ready", "navigationMs": milliseconds]
        session.ready = result
        #if DEBUG && DREL_ISOLATED_PREVIEW_TEST
        qaLog("ready", ["navigationMs": milliseconds])
        #endif
        let waiting = session.waitReady
        session.waitReady.removeAll()
        waiting.forEach { $0(result, nil) }
    }

    private func closed(_ id: String, failed: Bool) {
        guard let session, session.id == id, session.terminal == nil else { return }
        let result = ["status": failed ? "failed" : "closed"]
        session.terminal = result
        #if DEBUG && DREL_ISOLATED_PREVIEW_TEST
        qaLog("closed", [
            "failed": failed,
            "sessionMs": (ProcessInfo.processInfo.systemUptime - session.started) * 1000
        ])
        #endif
        let waiting = session.waitReady + session.waitClosed
        session.waitReady.removeAll()
        session.waitClosed.removeAll()
        waiting.forEach { $0(result, nil) }
    }
}
