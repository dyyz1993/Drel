import UIKit
import os
#if DEBUG && DREL_ISOLATED_PREVIEW_TEST
import WebKit
import CryptoKit
import Security
import Network
import WebBridgeKit
#endif

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    private var appDelegate: AppDelegate? {
        UIApplication.shared.delegate as? AppDelegate
    }

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = DebugWindow(windowScene: windowScene)
        #if DEBUG && DREL_ISOLATED_PREVIEW_TEST
        window.rootViewController = DrelIsolatedPreviewQAController()
        window.makeKeyAndVisible()
        self.window = window
        return
        #endif
        window.rootViewController = TabBarController()
        let hasExplicitLaunchDestination = connectionOptions.notificationResponse != nil
            || !connectionOptions.urlContexts.isEmpty
            || !connectionOptions.userActivities.isEmpty
        appDelegate?.markSceneLaunchDestination(hasExplicitLaunchDestination)
        window.makeKeyAndVisible()
        self.window = window

        appDelegate?.adoptSceneWindow(
            window,
            hasExplicitLaunchDestination: hasExplicitLaunchDestination
        )

        // Scene cold launches deliver URLs here, not in launchOptions.
        // Notification taps keep their existing UNUserNotificationCenter routing.
        if connectionOptions.notificationResponse == nil {
            DispatchQueue.main.async { [weak self] in
                self?.openURLContexts(connectionOptions.urlContexts)
                self?.continueUserActivities(connectionOptions.userActivities)
            }
        }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        openURLContexts(URLContexts)
    }

    private static let handoffLog = OSLog(subsystem: Bundle.main.bundleIdentifier ?? "Drel", category: "app-link")

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        continueUserActivities([userActivity])
    }

    private func openURLContexts(_ contexts: Set<UIOpenURLContext>) {
        os_log("scene openURLContexts: %d url(s)", log: Self.handoffLog, type: .default, contexts.count)
        for context in contexts {
            _ = appDelegate?.application(UIApplication.shared, open: context.url)
        }
    }

    private func continueUserActivities(_ activities: Set<NSUserActivity>) {
        for activity in activities where activity.activityType == NSUserActivityTypeBrowsingWeb {
            guard let url = activity.webpageURL else { continue }
            _ = appDelegate?.handleUniversalLink(url)
        }
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        #if DEBUG && DREL_ISOLATED_PREVIEW_TEST
        return
        #endif
        appDelegate?.applicationDidBecomeActive(UIApplication.shared)
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        #if DEBUG && DREL_ISOLATED_PREVIEW_TEST
        return
        #endif
        appDelegate?.applicationWillEnterForeground(UIApplication.shared)
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        #if DEBUG && DREL_ISOLATED_PREVIEW_TEST
        return
        #endif
        appDelegate?.applicationDidEnterBackground(UIApplication.shared)
    }
}

#if DEBUG && DREL_ISOLATED_PREVIEW_TEST
// A deliberately minimal host for the isolated benchmark. It installs only
// the preview bridge and uses an ephemeral web store, never the Drel runtime.
@MainActor
private final class DrelIsolatedPreviewQAController: UIViewController, WKNavigationDelegate {
    override func loadView() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        DrelQATestTrust.configureNetwork(for: config.websiteDataStore)
        // Match the production immersive presentation: edge to edge, no
        // scroll-view inset adjustment, and the same bottom-bar script.
        config.userContentController.addUserScript(WKUserScript(
            source: DrelWebRuntimeContract.presentationScript(for: .immersive),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        config.userContentController.add(
            DrelWebPreviewViewController.DrelQATimingRelay(), name: "DrelQATiming")
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.navigationDelegate = self
        DrelWebPreviewHostExtension.installIsolatedQA(on: webView)
        view = webView
        DrelWebPreviewViewController.DrelQATiming.log("launch")
        if let source = DrelWebPreviewPolicy.qaSourceURL {
            webView.load(URLRequest(url: source))
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let frame = action.targetFrame else { decisionHandler(.cancel); return }
        if frame.isMainFrame {
            guard let url = action.request.url,
                  DrelWebPreviewPolicy.allowsSource(url, verifiedEntry: nil) else {
                decisionHandler(.cancel); return
            }
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        DrelQATestTrust.handle(challenge, completionHandler: completionHandler)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let error = error as NSError
        NSLog("[DrelQA] Initial page failed: domain=%@ code=%ld", error.domain, error.code)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Like production, republish after the document commits: the layout-time
        // publish ran against the previous (empty) document.
        publishBottomInset()
    }

    private func publishBottomInset() {
        guard let webView = view as? WKWebView else { return }
        let bottom = view.safeAreaInsets.bottom
        webView.scrollView.contentInset.bottom = bottom
        webView.evaluateJavaScript(
            "window.__drelSafeAreaBottom=\(bottom);"
            + "document.documentElement&&document.documentElement.style.setProperty('--drel-safe-area-bottom','\(bottom)px');")
    }

    private var loggedLayout = false

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let webView = view as? WKWebView else { return }
        let bottom = view.safeAreaInsets.bottom
        if webView.scrollView.contentInset.bottom != bottom {
            publishBottomInset()
        }
        guard !loggedLayout else { return }
        loggedLayout = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, let webView = self.view as? WKWebView else { return }
            let inset = webView.scrollView.adjustedContentInset
            DrelWebPreviewViewController.DrelQATiming.log("layout", [
                "viewFrame": NSCoder.string(for: self.view.frame),
                "safeArea": NSCoder.string(for: self.view.safeAreaInsets),
                "adjustedInset": NSCoder.string(for: inset),
                "contentInset": NSCoder.string(for: webView.scrollView.contentInset),
                "windowFrame": webView.window.map { NSCoder.string(for: $0.frame) } ?? "",
                "insetBehavior": webView.scrollView.contentInsetAdjustmentBehavior.rawValue
            ])
        }
    }
}

// Test-only: pin one bundled public certificate and still require standard
// TLS hostname and validity checks. No production build includes this code.
enum DrelQATestTrust {
    static func configureNetwork(for dataStore: WKWebsiteDataStore) {
        guard #available(iOS 17.0, *), let host = DrelWebPreviewPolicy.qaSourceURL?.host,
              let suffix = Bundle.main.object(forInfoDictionaryKey: "DrelQAAssetHostSuffix") as? String,
              !suffix.isEmpty else { return }
        // Override proxying only for this ephemeral test store. The QA hosts
        // connect directly; every other host gets a closed loopback proxy.
        var proxy = ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: 9))
        proxy.allowFailover = false
        proxy.excludedDomains = [host, String(suffix.dropFirst())]
        dataStore.proxyConfigurations = [proxy]
    }
    static func handle(_ challenge: URLAuthenticationChallenge,
                       completionHandler: (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust else {
            completionHandler(.performDefaultHandling, nil); return
        }
        guard DrelWebPreviewPolicy.allowsQACertificate(host: space.host, port: space.port),
              let trust = space.serverTrust,
              let encoded = Bundle.main.object(forInfoDictionaryKey: "DrelQATestCertificateDER") as? String,
              let expected = Data(base64Encoded: encoded), !expected.isEmpty,
              let pinned = SecCertificateCreateWithData(nil, expected as CFData),
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first,
              SHA256.hash(data: SecCertificateCopyData(leaf) as Data) == SHA256.hash(data: expected),
              SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, space.host as CFString)) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust, [pinned] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else {
            NSLog("[DrelQA] Pinned test certificate rejected")
            completionHandler(.cancelAuthenticationChallenge, nil); return
        }
        NSLog("[DrelQA] Pinned test certificate accepted")
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}
#endif
