import UIKit
import WebKit
import SnapKit
import WebBridgeKit

/// A pushed package opened from the directory it was unpacked into
/// (ADR-0008): plain WebKit over files on this phone, with no bridge to the
/// app — the page gets nothing a browser tab would not give it. Links out of
/// the package leave for Safari.
final class StoredContentPageViewController: UIViewController, WKNavigationDelegate, WKUIDelegate {

    private let directory: URL
    private let entry: String
    private let pageTitle: String
    private let webView: WKWebView

    init(title: String, directory: URL, entry: String) {
        self.pageTitle = title
        self.directory = directory.standardizedFileURL
        self.entry = entry
        let configuration = WKWebViewConfiguration()
        // A pushed page is expected to run its own scripts; newer SDKs
        // default WebKit to none, so say it here.
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ThemeTokens.Color.background
        title = pageTitle
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            image: LucideIcon.xmark.templateImage(pointSize: 18),
            style: .plain, target: self, action: #selector(close))
        navigationItem.leftBarButtonItem?.accessibilityLabel = L10n.tr("message.stored.page.close")
        navigationItem.leftBarButtonItem?.accessibilityIdentifier = "message.stored.page.close"

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.accessibilityIdentifier = "message.stored.page.web"
        webView.allowsBackForwardNavigationGestures = true
        view.addSubview(webView)
        webView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        let file = directory.appendingPathComponent(entry).standardizedFileURL
        guard file.path.hasPrefix(directory.path + "/") else {
            showFailure()
            return
        }
        // WebKit takes the directory off the URL itself: given one without a
        // trailing slash it loads the page and keeps every `assets/` resource
        // out (DrelStoredContentTests.testPackagePageLoadsThePackagesOwnStylesheet).
        webView.loadFileURL(file, allowingReadAccessTo: directory)
    }

    @objc private func close() {
        dismiss(animated: true)
    }

    private func showFailure() {
        let label = UILabel()
        label.text = L10n.tr("message.stored.package_rejected")
        label.font = ThemeTokens.Typography.body
        label.textColor = ThemeTokens.Color.textSecondary
        label.numberOfLines = 0
        label.textAlignment = .center
        view.addSubview(label)
        label.snp.makeConstraints { make in
            make.center.equalToSuperview()
            make.width.equalToSuperview().offset(-64)
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        // Files of the package only: nothing outside its directory, and no
        // other scheme handed to WebKit from a file page.
        if url.isFileURL, url.standardizedFileURL.path.hasPrefix(directory.path + "/") {
            decisionHandler(.allow)
            return
        }
        if url.scheme == "about" {
            decisionHandler(.allow)
            return
        }
        if ["http", "https"].contains(url.scheme?.lowercased() ?? ""), UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
        }
        decisionHandler(.cancel)
    }

    // MARK: - WKUIDelegate

    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // No popups: a target=_blank link goes where any other link goes.
        if let url = navigationAction.request.url {
            _ = webView.load(URLRequest(url: url))
        }
        return nil
    }
}
