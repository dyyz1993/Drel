import UIKit
import WebKit
import WebBridgeKit

/// A page the host itself publishes (the SDK Lab examples under
/// `drel.app/lab/examples/`), shown in a draggable panel: 80% of the height
/// by default, dragged up to full screen, and dragged on down past the
/// sheet's own top edge to close; the button and an escape gesture close it
/// too. A full-screen panel dragged down only comes back to the sheet, so a
/// full-screen page is never closed by accident. The same web view serves
/// both detents, so the page keeps its state and scroll position while the
/// panel moves.
///
/// The page is wired to the real bridge exactly like the lab page: the host
/// vouches for the document (`isHostOwnedDocument`), so gesture-gated and
/// consent-gated actions still apply, and nothing else is relaxed. Unlike the
/// VOT web preview this panel has no grant URL and no per-asset host; its
/// navigation policy is the lab site's own.
/// Navigation rules for one host-owned page family. The lab examples pass
/// their own; the initial URL and every later navigation are judged by it.
struct DrelHostPageDocument {
    /// The only URL this panel loads.
    let initialURL: URL
    /// Whether a later navigation may proceed. Main-frame GET/HEAD only; the
    /// panel never opens new windows.
    let allowsURL: (URL) -> Bool
}

@MainActor
final class DrelHostPageViewController: UIViewController {
    enum Presentation: String, CaseIterable {
        case sheet, fullscreen
    }

    let document: DrelHostPageDocument
    private let pageTitle: String
    private(set) var presentation: Presentation
    private let onDismiss: () -> Void

    private let panel = UIView()
    private var panelConstraint: NSLayoutConstraint?
    let backButton = UIButton(type: .system)
    let expandButton = UIButton(type: .system)
    let header = UIStackView()
    private var webView: WKWebView?
    /// The one web view the panel keeps across both detents. Read-only, for
    /// tests that prove expanding does not rebuild the page.
    var pageWebView: WKWebView? { webView }

    // Runtime fullscreen state. Internal, not private: the behaviour lives in
    // `DrelHostPageViewController+Fullscreen` and the tests read it.
    /// The page asked for fullscreen through the `fullscreen` action.
    var runtimeFullscreenEnabled = false
    /// Where the panel was before the page went fullscreen; leaving it brings
    /// the panel back there.
    var detentBeforeRuntimeFullscreen: Presentation?
    /// The edge control of a runtime fullscreen page: it brings the header
    /// back, so closing never depends on the page behaving.
    let revealHeaderButton = UIButton(type: .system)
    var headerBottomConstraint: NSLayoutConstraint?
    var pageTopToSafeAreaConstraint: NSLayoutConstraint?

    /// Owns the bridge for this page and stops its streams on dismissal.
    private var bridgeLink: DrelHostPageBridgeLink?
    /// The page's bridge: the panel tells it when it moved the container.
    var pageBridge: WebJavaScriptBridge? { bridgeLink?.javascriptBridge }
    /// Set by a test to see what the panel tells the page about a change of
    /// its own.
    var onHostFullscreenChange: ((Bool) -> Void)?
    /// Set when a close stopped the page's streams and handed the bridge back.
    private(set) var streamsWereStopped = false
    private(set) var bridgeWasRecycled = false
    /// Test seam: sees the dismissal the panel reports to its presenter.
    var onDismissForTesting: (() -> Void)?
    /// Test seam: replaces the UIKit dismissal, which is a no-op on a
    /// controller that was never presented.
    var dismissForTesting: ((@escaping () -> Void) -> Void)?
    /// Set by a test to see what UIKit is told each time the status bar is
    /// asked about again.
    var onStatusBarAppearanceRefresh: (() -> Void)?
    var presentationFinished = false
    var pendingDismissal = false
    var dragOrigin: CGFloat?
    var isSettling = false

    /// Distance from the top edge to the sheet's resting position. The sheet
    /// shows 80% of the height, which leaves the lab's title bar visible as
    /// the thing to swipe back to; 0 means full screen.
    var sheetTopInset: CGFloat { (view.bounds.height * 0.2).rounded() }
    var panelTopConstant: CGFloat { panelConstraint?.constant ?? 0 }

    init(document: DrelHostPageDocument, title: String, presentation: Presentation, onDismiss: @escaping () -> Void) {
        self.document = document
        self.pageTitle = title
        self.presentation = presentation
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
        isModalInPresentation = true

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

        let pageWebView = makeWebView()
        webView = pageWebView
        let heading = UILabel()
        heading.text = pageTitle.isEmpty ? "示例应用" : pageTitle
        heading.textColor = ThemeTokens.Color.text
        heading.font = .preferredFont(forTextStyle: .headline)
        heading.adjustsFontForContentSizeCategory = true
        heading.lineBreakMode = .byTruncatingTail
        heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        heading.accessibilityIdentifier = "DrelHostPage.title"

        backButton.setImage(LucideIcon.arrowLeft.templateImage(), for: .normal)
        backButton.tintColor = ThemeTokens.Color.text
        backButton.accessibilityLabel = "返回上一页"
        backButton.accessibilityIdentifier = "DrelHostPage.back"
        backButton.isEnabled = false
        backButton.addTarget(self, action: #selector(goBack), for: .touchUpInside)

        expandButton.setTitle("全屏", for: .normal)
        expandButton.tintColor = ThemeTokens.Color.text
        expandButton.accessibilityLabel = "全屏"
        expandButton.accessibilityIdentifier = "DrelHostPage.fullscreen"
        expandButton.isHidden = presentation == .fullscreen
        expandButton.addTarget(self, action: #selector(expandPanel(_:)), for: .touchUpInside)

        let close = UIButton(type: .system)
        close.setImage(LucideIcon.xmark.templateImage(), for: .normal)
        close.tintColor = ThemeTokens.Color.text
        close.accessibilityLabel = "关闭示例"
        close.accessibilityIdentifier = "DrelHostPage.close"
        close.addTarget(self, action: #selector(closePanel), for: .touchUpInside)

        header.addArrangedSubview(backButton)
        header.addArrangedSubview(heading)
        header.addArrangedSubview(expandButton)
        header.addArrangedSubview(close)
        header.alignment = .center
        header.spacing = 4
        header.translatesAutoresizingMaskIntoConstraints = false
        // Like the system sheet, the title bar drags the panel between its
        // sheet and full detents without rebuilding the web view.
        header.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(handleHeaderPan(_:))))

        pageWebView.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(header)
        panel.addSubview(pageWebView)
        configureRevealHeaderButton()
        panel.addSubview(revealHeaderButton)
        let expandWidth = expandButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44)
        expandWidth.priority = UILayoutPriority(999)
        // The page starts under the header; a runtime fullscreen page starts
        // at the safe area instead (see `DrelHostPageViewController+Fullscreen`).
        let headerBottom = pageWebView.topAnchor.constraint(equalTo: header.bottomAnchor)
        headerBottomConstraint = headerBottom
        headerBottom.isActive = true
        pageTopToSafeAreaConstraint = pageWebView.topAnchor.constraint(equalTo: panel.safeAreaLayoutGuide.topAnchor)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: panel.safeAreaLayoutGuide.topAnchor),
            header.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
            backButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            backButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            expandWidth,
            expandButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            close.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            close.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            pageWebView.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            pageWebView.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            pageWebView.bottomAnchor.constraint(equalTo: panel.safeAreaLayoutGuide.bottomAnchor),
            revealHeaderButton.topAnchor.constraint(equalTo: panel.safeAreaLayoutGuide.topAnchor, constant: 8),
            revealHeaderButton.leadingAnchor.constraint(equalTo: panel.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            revealHeaderButton.widthAnchor.constraint(equalToConstant: 44),
            revealHeaderButton.heightAnchor.constraint(equalToConstant: 44)
        ])
        observeRuntimeFullscreen()
        updateHeaderAccessibilityActions()
        pageWebView.load(URLRequest(url: document.initialURL, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 20))
    }

    /// A runtime fullscreen page owns the whole screen, status bar included.
    override var prefersStatusBarHidden: Bool {
        runtimeFullscreenEnabled && presentation == .fullscreen
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Keep the resting position valid across rotation and size changes,
        // but never fight an active drag or settle animation.
        guard dragOrigin == nil, !isSettling else { return }
        updatePanelHeight()
    }

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        DrelWebRuntimeContract.install(on: configuration)
        // `window.BarkBridge` is not injected by the bridge object itself:
        // the pooled configuration carries it as a document-start script. The
        // lab's own page defines the object inline, the example pages do not —
        // without this line a lab example answered "open this page in Drel"
        // while running inside Drel (device pass on build 180).
        configuration.userContentController.addUserScript(WebBridgePool.bridgeUserScript)
        // `pickImage` and `captureScreenshot` hand the page a `wbk-blob://`
        // address. Only the pooled configuration registers the handler for
        // it, so without this line the example pages received a picture they
        // could not show.
        configuration.setURLSchemeHandler(WebBlobURLSchemeHandler(), forURLScheme: WebBlobURLSchemeHandler.scheme)
        let pageWebView = WKWebView(frame: .zero, configuration: configuration)
        pageWebView.allowsBackForwardNavigationGestures = false
        pageWebView.navigationDelegate = self
        pageWebView.uiDelegate = self
        bridgeLink = DrelHostPageBridgeLink(
            webView: pageWebView,
            isHostOwnedDocument: { [document] url in document.allowsURL(url) }
        )
        bridgeLink?.onStreamsStopped = { [weak self] in self?.streamsWereStopped = true }
        bridgeLink?.onRecycled = { [weak self] in self?.bridgeWasRecycled = true }
        return pageWebView
    }

    private func updatePanelHeight() {
        if panelConstraint == nil {
            panelConstraint = panel.topAnchor.constraint(equalTo: view.topAnchor)
            panelConstraint?.isActive = true
        }
        panelConstraint?.constant = presentation == .sheet ? sheetTopInset : 0
    }

    @objc private func expandPanel(_ button: UIButton) {
        settle(expanded: true, releaseVelocityY: -1200)
    }

    @objc private func handleHeaderPan(_ recognizer: UIPanGestureRecognizer) {
        dragHeader(
            state: recognizer.state,
            translationY: recognizer.translation(in: view).y,
            velocityY: recognizer.velocity(in: view).y
        )
    }

    func setPanelTop(_ constant: CGFloat) {
        let clamped = min(max(constant, 0), sheetTopInset)
        panelConstraint?.constant = clamped
        panel.layer.cornerRadius = sheetTopInset > 0 ? 16 * clamped / sheetTopInset : 0
        view.layoutIfNeeded()
    }

    func settle(expanded: Bool, releaseVelocityY: CGFloat) {
        let target: CGFloat = expanded ? 0 : sheetTopInset
        presentation = expanded ? .fullscreen : .sheet
        expandButton.isHidden = expanded
        updateHeaderAccessibilityActions()
        refreshStatusBarAppearance()
        // Off the full detent while the page believed it was fullscreen: the
        // host moved the panel (a drag, the 恢复半屏 action), so the page is
        // told it is no longer fullscreen.
        if runtimeFullscreenEnabled, !expanded { runtimeFullscreenEndedByHost() }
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

    /// Asks UIKit about the status bar again. `prefersStatusBarHidden` reads
    /// `presentation`, so this must come after `presentation` has its new
    /// value: asked before the panel settled, it answered for the old
    /// presentation and a page that went fullscreen kept the status bar.
    func refreshStatusBarAppearance() {
        setNeedsStatusBarAppearanceUpdate()
        onStatusBarAppearanceRefresh?()
    }

    func updateHeaderAccessibilityActions() {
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

    @objc func closePanel() {
        finish()
    }

    @objc private func goBack() {
        guard let webView, webView.canGoBack else { return }
        webView.goBack()
    }

    override func accessibilityPerformEscape() -> Bool {
        closePanel()
        return true
    }

    func finish() {
        guard !pendingDismissal else { return }
        pendingDismissal = true
        // A page in fullscreen hears that it is over before the panel goes.
        if runtimeFullscreenEnabled { announceFullscreenChange(enabled: false) }
        webView?.stopLoading()
        bridgeLink?.stopStreamsAndRecycle()
        if presentationFinished { dismissPanel() }
    }

    func dismissPanel() {
        if let dismissForTesting {
            dismissForTesting { [onDismiss, onDismissForTesting] in
                onDismiss()
                onDismissForTesting?()
            }
            return
        }
        dismiss(animated: !UIAccessibility.isReduceMotionEnabled) {
            self.onDismiss()
            self.onDismissForTesting?()
        }
    }
}
