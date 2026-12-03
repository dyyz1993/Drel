import UIKit
import WebKit
import WebBridgeKit

@MainActor
final class DrelWebPreviewViewController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    #if DEBUG && DREL_ISOLATED_PREVIEW_TEST
    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        DrelQATestTrust.handle(challenge, completionHandler: completionHandler)
    }

    // Test-only relay: it only logs beacon timestamps and the host process
    // footprint. It grants the preview page no native capability.
    enum DrelQATiming {
        static func footprintMB() -> Double? {
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<UInt32>.size)
            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            guard result == KERN_SUCCESS else { return nil }
            return Double(info.phys_footprint) / 1_048_576
        }

        static func log(_ event: String, _ fields: [String: Any] = [:]) {
            var record = fields
            record["ms"] = Int(Date().timeIntervalSince1970 * 1000)
            record["footprintMB"] = footprintMB().map { (Double(round($0 * 10) / 10)) } ?? -1
            let data = (try? JSONSerialization.data(withJSONObject: record)) ?? Data()
            NSLog("[DrelQA][%@] %@", event, String(decoding: data, as: UTF8.self))
        }
    }

    final class DrelQATimingRelay: NSObject, WKScriptMessageHandler {
        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any] else { return }
            DrelQATiming.log("page", body)
        }
    }
    #endif
    enum Presentation: String, CaseIterable {
        case sheet, fullscreen
    }

    private let grant: URL
    private let previewTitle: String
    private(set) var presentation: Presentation
    private let onReady: () -> Void
    private let onDismiss: (Bool) -> Void
    private var panelConstraint: NSLayoutConstraint?
    private let panel = UIView()
    private let backButton = UIButton(type: .system)
    let expandButton = UIButton(type: .system)
    private let header = UIStackView()
    private let failureBanner = UIStackView()
    private let failureMessage = UILabel()
    private var webView: WKWebView?
    private var presentationFinished = false
    private var pendingDismissal: Bool?
    private var hasLoadedPage = false
    private var dragOrigin: CGFloat?
    private var isSettling = false

    /// Distance from the top edge to the sheet's resting position: the sheet
    /// shows 55% of the height; 0 means fullscreen.
    var sheetTopInset: CGFloat { (view.bounds.height * 0.45).rounded() }
    var panelTopConstant: CGFloat { panelConstraint?.constant ?? 0 }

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
        view.backgroundColor = ThemeTokens.Color.overlay
        view.accessibilityViewIsModal = true

        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.backgroundColor = ThemeTokens.Color.surface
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
        heading.textColor = ThemeTokens.Color.text
        heading.font = .preferredFont(forTextStyle: .headline)
        heading.adjustsFontForContentSizeCategory = true
        heading.lineBreakMode = .byTruncatingTail
        heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        backButton.setImage(LucideIcon.arrowLeft.templateImage(), for: .normal)
        backButton.tintColor = ThemeTokens.Color.text
        backButton.accessibilityLabel = "返回上一页"
        backButton.accessibilityIdentifier = "DrelWebPreview.back"
        backButton.isEnabled = false
        backButton.addTarget(self, action: #selector(goBack), for: .touchUpInside)

        expandButton.setTitle("全屏", for: .normal)
        expandButton.tintColor = ThemeTokens.Color.text
        expandButton.accessibilityLabel = "全屏"
        expandButton.accessibilityIdentifier = "DrelWebPreview.fullscreen"
        expandButton.isHidden = presentation == .fullscreen
        expandButton.addTarget(self, action: #selector(expandPreview(_:)), for: .touchUpInside)

        let close = UIButton(type: .system)
        close.setImage(LucideIcon.xmark.templateImage(), for: .normal)
        close.tintColor = ThemeTokens.Color.text
        close.accessibilityLabel = "关闭网页预览"
        close.accessibilityIdentifier = "DrelWebPreview.close"
        close.addTarget(self, action: #selector(closePreview), for: .touchUpInside)

        header.addArrangedSubview(backButton)
        header.addArrangedSubview(heading)
        header.addArrangedSubview(expandButton)
        header.addArrangedSubview(close)
        header.alignment = .center
        header.spacing = 4
        header.translatesAutoresizingMaskIntoConstraints = false
        // Like the system sheet, the title bar drags the preview between its
        // half and full detents without rebuilding the WebView.
        header.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(handleHeaderPan(_:))))
        panel.addSubview(header)
        updateHeaderAccessibilityActions()

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        #if DEBUG && DREL_ISOLATED_PREVIEW_TEST
        DrelQATestTrust.configureNetwork(for: configuration.websiteDataStore)
        configuration.userContentController.add(DrelQATimingRelay(), name: "DrelQATiming")
        #endif
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(webView)
        self.webView = webView

        failureMessage.text = "页面加载失败，请返回上一页或关闭预览。"
        failureMessage.textColor = ThemeTokens.Color.text
        failureMessage.font = .preferredFont(forTextStyle: .body)
        failureMessage.adjustsFontForContentSizeCategory = true
        failureMessage.numberOfLines = 0
        let dismissFailure = UIButton(type: .system)
        dismissFailure.setTitle("知道了", for: .normal)
        dismissFailure.tintColor = ThemeTokens.Color.text
        dismissFailure.titleLabel?.font = .preferredFont(forTextStyle: .body)
        dismissFailure.titleLabel?.adjustsFontForContentSizeCategory = true
        dismissFailure.accessibilityIdentifier = "DrelWebPreview.dismissFailure"
        dismissFailure.addTarget(self, action: #selector(hideNavigationFailure), for: .touchUpInside)
        failureBanner.axis = .horizontal
        failureBanner.alignment = .center
        failureBanner.spacing = 8
        failureBanner.isLayoutMarginsRelativeArrangement = true
        failureBanner.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 8)
        failureBanner.backgroundColor = ThemeTokens.Color.surfaceElevated
        failureBanner.translatesAutoresizingMaskIntoConstraints = false
        failureBanner.accessibilityIdentifier = "DrelWebPreview.navigationFailure"
        failureBanner.addArrangedSubview(failureMessage)
        failureBanner.addArrangedSubview(dismissFailure)
        failureBanner.isHidden = true
        panel.addSubview(failureBanner)

        let expandWidth = expandButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44)
        expandWidth.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: panel.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: panel.safeAreaLayoutGuide.trailingAnchor, constant: -8),
            header.topAnchor.constraint(equalTo: panel.safeAreaLayoutGuide.topAnchor),
            header.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
            backButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            backButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            expandWidth,
            expandButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            close.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            close.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            webView.topAnchor.constraint(equalTo: header.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: panel.safeAreaLayoutGuide.bottomAnchor),
            failureBanner.leadingAnchor.constraint(equalTo: webView.leadingAnchor),
            failureBanner.trailingAnchor.constraint(equalTo: webView.trailingAnchor),
            failureBanner.topAnchor.constraint(equalTo: webView.topAnchor),
            dismissFailure.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            dismissFailure.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
        webView.load(URLRequest(url: grant, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 20))
    }

    func didPresent() {
        presentationFinished = true
        #if DEBUG && DREL_ISOLATED_PREVIEW_TEST
        DrelQATiming.log("didPresent", ["presentation": presentation.rawValue])
        #endif
        if let pendingDismissal { dismissPreview(failed: pendingDismissal) }
    }

    private func updatePanelHeight() {
        if panelConstraint == nil {
            panelConstraint = panel.topAnchor.constraint(equalTo: view.topAnchor)
            panelConstraint?.isActive = true
        }
        panelConstraint?.constant = presentation == .sheet ? sheetTopInset : 0
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Keep the resting position valid across rotation and size changes,
        // but never fight an active drag or settle animation.
        guard dragOrigin == nil, !isSettling else { return }
        updatePanelHeight()
    }

    @objc private func expandPreview(_ button: UIButton) {
        settle(expanded: true, releaseVelocityY: -1200)
    }

    @objc private func handleHeaderPan(_ recognizer: UIPanGestureRecognizer) {
        dragHeader(
            state: recognizer.state,
            translationY: recognizer.translation(in: view).y,
            velocityY: recognizer.velocity(in: view).y
        )
    }

    /// Drives the panel between the half and full detents. Tests call this
    /// directly with synthesized gesture states.
    func dragHeader(state: UIGestureRecognizer.State, translationY: CGFloat, velocityY: CGFloat) {
        switch state {
        case .began:
            dragOrigin = panelTopConstant
        case .changed:
            guard let dragOrigin else { return }
            setPanelTop(dragOrigin + translationY)
        case .ended:
            guard let dragOrigin else { return }
            let startedExpanded = dragOrigin <= 1
            let progress = sheetTopInset > 0 ? 1 - panelTopConstant / sheetTopInset : 0
            let expand: Bool
            if startedExpanded {
                expand = progress > 0.8 && velocityY <= 700
            } else {
                expand = progress >= 0.2 || velocityY < -700
            }
            self.dragOrigin = nil
            settle(expanded: expand, releaseVelocityY: velocityY)
        case .cancelled, .failed:
            let startedExpanded = (dragOrigin ?? 0) <= 1
            dragOrigin = nil
            settle(expanded: startedExpanded, releaseVelocityY: 0)
        default:
            break
        }
    }

    private func setPanelTop(_ constant: CGFloat) {
        let clamped = min(max(constant, 0), sheetTopInset)
        panelConstraint?.constant = clamped
        panel.layer.cornerRadius = sheetTopInset > 0 ? 16 * clamped / sheetTopInset : 0
        view.layoutIfNeeded()
    }

    private func settle(expanded: Bool, releaseVelocityY: CGFloat) {
        let target: CGFloat = expanded ? 0 : sheetTopInset
        presentation = expanded ? .fullscreen : .sheet
        expandButton.isHidden = expanded
        updateHeaderAccessibilityActions()
        let distance = abs(panelTopConstant - target)
        let movesUp = panelTopConstant > target
        let assists = (movesUp && releaseVelocityY < 0) || (!movesUp && releaseVelocityY > 0)
        let springVelocity = assists ? min(abs(releaseVelocityY) / max(distance, 1), 8) : 0
        guard !UIAccessibility.isReduceMotionEnabled, distance >= 0.5 else {
            panelConstraint?.constant = target
            panel.layer.cornerRadius = expanded ? 0 : 16
            view.layoutIfNeeded()
            return
        }
        isSettling = true
        UIView.animate(
            withDuration: 0.4,
            delay: 0,
            usingSpringWithDamping: 0.86,
            initialSpringVelocity: springVelocity,
            options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
            self.panelConstraint?.constant = target
            self.panel.layer.cornerRadius = expanded ? 0 : 16
            self.view.layoutIfNeeded()
        } completion: { _ in
            self.isSettling = false
        }
    }

    private func updateHeaderAccessibilityActions() {
        header.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: presentation == .sheet ? "放大到全屏" : "恢复半屏") { [weak self] _ in
                // UIKit delivers custom actions on the main thread.
                MainActor.assumeIsolated {
                    guard let self else { return false }
                    self.settle(expanded: self.presentation == .sheet, releaseVelocityY: 0)
                    return true
                }
            }
        ]
    }

    @objc func closePreview() {
        finish(failed: false)
    }

    @objc private func goBack() {
        guard let webView, webView.canGoBack else { return }
        webView.goBack()
    }

    @objc private func hideNavigationFailure() {
        failureBanner.isHidden = true
    }

    private func reportNavigationFailure() {
        guard pendingDismissal == nil else { return }
        if !hasLoadedPage {
            finish(failed: true)
        } else {
            backButton.isEnabled = webView?.canGoBack ?? false
            failureBanner.isHidden = false
            UIAccessibility.post(notification: .announcement, argument: failureMessage.text)
        }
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
            if action.targetFrame?.isMainFrame == true { reportNavigationFailure() }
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
            if navigationResponse.isForMainFrame { reportNavigationFailure() }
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
        backButton.isEnabled = webView.canGoBack
        hideNavigationFailure()
        guard !hasLoadedPage && pendingDismissal == nil else { return }
        hasLoadedPage = true
        #if DEBUG && DREL_ISOLATED_PREVIEW_TEST
        DrelQATiming.log("didFinish", ["presentation": presentation.rawValue, "presented": presentationFinished])
        #endif
        onReady()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        backButton.isEnabled = webView.canGoBack
        if !hasLoadedPage || DrelWebPreviewPolicy.shouldReportLaterNavigationFailure(error) {
            reportNavigationFailure()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        backButton.isEnabled = webView.canGoBack
        if !hasLoadedPage || DrelWebPreviewPolicy.shouldReportLaterNavigationFailure(error) {
            reportNavigationFailure()
        }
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
