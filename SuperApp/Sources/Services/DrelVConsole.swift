import Foundation
import UIKit
import WebKit
import WebBridgeKit

/// User-facing web debug console for HTML apps.
///
/// `vconsole.min.js` ships in the app bundle and is injected as a document-start
/// user script, so console output and uncaught errors are captured before the
/// app's own first script runs. It is a Release feature: people debug the TestFlight
/// build on a real phone, where a desktop inspector is not attached.
///
/// Enabled by Settings → 「网页调试面板」, or for a single launch by `vconsole=1`
/// (`vconsole=0` forces it off).
///
/// Bundled library: `SuperApp/Resources/vconsole/vconsole.min.js` is the unmodified
/// `dist/vconsole.min.js` of vConsole 3.15.1 (MIT, Tencent) from npm `vconsole@3.15.1`
/// — `dist.integrity sha512-KH8XLdrq9T5YHJO/ixrjivHfmF2PC2CdVoK6RWZB4yftMykYIaXY1mxZYAic70vADM54kpMQF+dYmvl5NRNy1g==`,
/// file sha256 `341885ebd1db9f578514e86279a449c0a698be8826d94941808d6b556283ea16`.
/// To upgrade: `npm pack vconsole@<ver>`, replace the file, refresh both hashes here
/// and the version assertion in `DrelVConsoleTests`.
public enum DrelVConsole {
    public static let settingsKey = "drel.vconsole.enabled"
    public static let launchParameter = "vconsole"
    static let installedFlag = "__drelVConsole"

    private static let sourceLock = NSLock()
    private static var cachedSource: String?
    private static var installedControllers: Set<ObjectIdentifier> = []

    public static var isEnabledBySetting: Bool {
        get { UserDefaults.standard.bool(forKey: settingsKey) }
        set { UserDefaults.standard.set(newValue, forKey: settingsKey) }
    }

    /// `vconsole=1|true|on|yes` forces on, `vconsole=0|false|off|no` forces off;
    /// anything else follows the Settings toggle.
    public static func shouldEnable(parameters: [String: String]) -> Bool {
        switch parameters[launchParameter]?.trimmingCharacters(in: .whitespaces).lowercased() {
        case "1", "true", "on", "yes":
            return true
        case "0", "false", "off", "no":
            return false
        default:
            return isEnabledBySetting
        }
    }

    /// The bundled vConsole followed by its bootstrap, or nil when the resource is
    /// missing from the app bundle. The bootstrap is idempotent so evaluating it into
    /// an already-loaded page is safe.
    public static func scriptSource() -> String? {
        sourceLock.lock()
        defer { sourceLock.unlock() }
        if let cachedSource { return cachedSource }
        let candidates = [
            Bundle.main.url(forResource: "vconsole.min", withExtension: "js"),
            Bundle.main.url(forResource: "vconsole.min", withExtension: "js", subdirectory: "vconsole")
        ]
        guard let url = candidates.compactMap({ $0 }).first,
              let library = try? String(contentsOf: url, encoding: .utf8),
              library.contains("VConsole") else {
            NSLog("[VConsole] bundled vconsole.min.js is missing")
            return nil
        }
        let source = """
        \(library)
        ;(function () {
          if (window.\(installedFlag)) return;
          if (typeof window.VConsole !== 'function') return;
          var dark = !!(window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches);
          window.\(installedFlag) = new window.VConsole({ theme: dark ? 'dark' : 'light' });
        })();
        """
        cachedSource = source
        return source
    }

    public static func makeUserScript() -> WKUserScript? {
        guard let source = scriptSource() else { return nil }
        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }

    /// Installs the document-start script for every later navigation and, when the
    /// web view already shows a document, evaluates the same source so the panel
    /// shows up on the current page without a reload.
    @MainActor
    public static func install(into webView: WKWebView) {
        guard let source = scriptSource() else { return }
        let controller = webView.configuration.userContentController
        sourceLock.lock()
        let controllerID = ObjectIdentifier(controller)
        let needsScript = !installedControllers.contains(controllerID)
        if needsScript { installedControllers.insert(controllerID) }
        sourceLock.unlock()
        if needsScript {
            controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        if let url = webView.url, !url.absoluteString.hasPrefix("about:") {
            webView.evaluateJavaScript(source, completionHandler: nil)
        }
    }

    /// Late attach for a web view that is already on screen (restored sessions,
    /// pooled instances). Safe to call when nothing is showing.
    @MainActor
    public static func attachIfPossible() {
        guard let browser = WebBrowserManager.shared.getCurrentBrowser(),
              let webView = findWebView(in: browser.view) else { return }
        install(into: webView)
    }

    @MainActor
    private static func findWebView(in view: UIView) -> WKWebView? {
        if let webView = view as? WKWebView { return webView }
        for child in view.subviews {
            if let webView = findWebView(in: child) { return webView }
        }
        return nil
    }
}

public final class DrelVConsoleHostExtension: NSObject, WebBrowserHostExtension {
    public init() {}

    public func install(on webView: WKWebView, bridge: WebJavaScriptBridge) {
        DrelVConsole.install(into: webView)
    }
}

/// One host extension for the next immersive page: the OAuth bridge when the app
/// declares authorization, plus vConsole when the user asked for it.
public final class DrelBrowserHostExtension: NSObject, WebBrowserHostExtension {
    private let parts: [WebBrowserHostExtension]

    public init(parts: [WebBrowserHostExtension]) {
        self.parts = parts
    }

    public func install(on webView: WKWebView, bridge: WebJavaScriptBridge) {
        for part in parts { part.install(on: webView, bridge: bridge) }
    }
}
