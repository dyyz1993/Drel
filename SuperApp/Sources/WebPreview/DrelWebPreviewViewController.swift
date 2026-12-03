import UIKit
import WebKit

@MainActor
final class DrelWebPreviewViewController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    enum Presentation: String, CaseIterable {
        case sheet, fullscreen
    }

    private let grant: URL
    private let previewTitle: String
    private var presentation: Presentation
    private let onReady: () -> Void
    private let onDismiss: (Bool) -> Void
    private var panelConstraint: NSLayoutConstraint?
    private let panel = UIView()
    private var webView: WKWebView?
    private var presentationFinished = false
    private var pendingDismissal: Bool?
    private var hasLoadedPage = false

    init(
        grant: URL,
        title: String,
        presentation: Presentation,
        onReady: @escaping () -> Void,
        onDismiss: @escaping (Bool) -> Void
    ) {
        self.grant = grant
        self.previewTitle = title
        self.presentation = presentation
        self.onReady = onReady
        self.onDismiss = onDismiss
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalPresentationCapturesStatusBarAppearance = true
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        view.accessibilityViewIsModal = true

        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.backgroundColor = .systemBackground
        panel.layer.cornerRadius = presentation == .sheet ? 16 : 0
        panel.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        panel.clipsToBounds = true
        view.addSubview(panel)
        NSLayoutConstraint.activate([
            panel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            panel.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        updatePanelHeight()

        let heading = UILabel()
        heading.text = previewTitle.isEmpty ? "网页预览" : previewTitle
        heading.font = .preferredFont(forTextStyle: .headline)
        heading.adjustsFontForContentSizeCategory = true
        heading.lineBreakMode = .byTruncatingTail
        heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let expand = UIButton(type: .system)
        expand.setImage(UIImage(systemName: "arrow.up.left.and.arrow.down.right"), for: .normal)
        expand.accessibilityLabel = "全屏"
        expand.accessibilityIdentifier = "DrelWebPreview.fullscreen"
        expand.isHidden = presentation == .fullscreen
        expand.addTarget(self, action: #selector(expandPreview(_:)), for: .touchUpInside)

        let close = UIButton(type: .system)
        close.setImage(UIImage(systemName: "xmark"), for: .normal)
        close.accessibilityLabel = "关闭网页预览"
        close.accessibilityIdentifier = "DrelWebPreview.close"
        close.addTarget(self, action: #selector(closePreview), for: .touchUpInside)

        let header = UIStackView(arrangedSubviews: [heading, expand, close])
        header.alignment = .center
        header.spacing = 4
        header.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(header)

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(webView)
        self.webView = webView

        let expandWidth = expand.widthAnchor.constraint(greaterThanOrEqualToConstant: 44)
        expandWidth.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: panel.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: panel.safeAreaLayoutGuide.trailingAnchor, constant: -8),
            header.topAnchor.constraint(equalTo: panel.safeAreaLayoutGuide.topAnchor),
            header.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
            expandWidth,
            expand.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            close.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            close.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            webView.topAnchor.constraint(equalTo: header.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: panel.safeAreaLayoutGuide.bottomAnchor)
        ])
        webView.load(URLRequest(url: grant, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 20))
    }

    func didPresent() {
        presentationFinished = true
        if let pendingDismissal { dismissPreview(failed: pendingDismissal) }
    }

    private func updatePanelHeight() {
        panelConstraint?.isActive = false
        panelConstraint = presentation == .sheet
            ? panel.heightAnchor.constraint(equalTo: view.heightAnchor, multiplier: 0.55)
            : panel.topAnchor.constraint(equalTo: view.topAnchor)
        panelConstraint?.isActive = true
    }

    @objc private func expandPreview(_ button: UIButton) {
        presentation = .fullscreen
        updatePanelHeight()
        button.isHidden = true
        if UIAccessibility.isReduceMotionEnabled {
            panel.layer.cornerRadius = 0
            view.layoutIfNeeded()
        } else {
            UIView.animate(withDuration: 0.25) {
                self.panel.layer.cornerRadius = 0
                self.view.layoutIfNeeded()
            }
        }
    }

    @objc func closePreview() {
        finish(failed: false)
    }

    override func accessibilityPerformEscape() -> Bool {
        closePreview()
        return true
    }

    private func finish(failed: Bool) {
        guard pendingDismissal == nil else { return }
        pendingDismissal = failed
        webView?.stopLoading()
        if presentationFinished { dismissPreview(failed: failed) }
    }

    private func dismissPreview(failed: Bool) {
        dismiss(animated: !UIAccessibility.isReduceMotionEnabled) {
            self.onDismiss(failed)
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard action.targetFrame != nil,
              let url = action.request.url,
              DrelWebPreviewPolicy.allowsNavigation(url, from: grant),
              ["GET", "HEAD"].contains(action.request.httpMethod ?? "GET") else {
            decisionHandler(.cancel)
            if action.targetFrame?.isMainFrame == true && !hasLoadedPage { finish(failed: true) }
            return
        }
        // New windows and cross-origin frames cannot navigate the preview.
        decisionHandler(.allow)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        guard let response = navigationResponse.response as? HTTPURLResponse,
              let url = response.url,
              DrelWebPreviewPolicy.allowsNavigation(url, from: grant),
              (200..<300).contains(response.statusCode),
              navigationResponse.canShowMIMEType else {
            decisionHandler(.cancel)
            if navigationResponse.isForMainFrame && !hasLoadedPage { finish(failed: true) }
            return
        }
        if navigationResponse.isForMainFrame && !hasLoadedPage,
           !["text/html", "application/xhtml+xml"].contains(response.mimeType?.lowercased() ?? "") {
            decisionHandler(.cancel)
            finish(failed: true)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !hasLoadedPage && pendingDismissal == nil else { return }
        hasLoadedPage = true
        onReady()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if !hasLoadedPage { finish(failed: true) }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if !hasLoadedPage { finish(failed: true) }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(failed: true)
    }

    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping (WKPermissionDecision) -> Void
    ) {
        decisionHandler(.deny)
    }
}
