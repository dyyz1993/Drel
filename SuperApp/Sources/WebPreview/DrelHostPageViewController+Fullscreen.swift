import UIKit
import WebBridgeKit

// MARK: - Runtime fullscreen (the `fullscreen` action)
//
// The framework's fullscreen handler posts
// `webBridgeKitFullscreenChanged` for the web view that asked. Its own
// browser controller answers by hiding its navigation bar and the status
// bar; this panel is not that controller, so it answers the same way for its
// own page. On: the header and the status bar go away and the page gets the
// whole screen. Off: both come back and the panel returns to the detent it
// had before. One edge control stays throughout, so closing the example
// never depends on the page behaving.
//
// The other direction matters too: when the host moves the panel off the
// full detent (a drag, the 恢复半屏 action, the panel closing) the page is
// told with `onFullscreenChange { enabled: false, source: "host" }`, so its
// own controls follow the container instead of waiting for a
// `fullscreen({ enabled: false })` that never comes. The page's own calls
// are announced by the framework with `source: "page"` and are not repeated.

extension DrelHostPageViewController {
    static let revealHeaderAccessibilityIdentifier = "DrelHostPage.revealHeader"

    /// The floating control of a runtime fullscreen page.
    func configureRevealHeaderButton() {
        revealHeaderButton.setImage(LucideIcon.chevronDown.templateImage(), for: .normal)
        revealHeaderButton.tintColor = ThemeTokens.Color.text
        revealHeaderButton.backgroundColor = ThemeTokens.Color.surfaceElevated
        revealHeaderButton.layer.cornerRadius = 22
        revealHeaderButton.layer.borderWidth = 1
        revealHeaderButton.layer.borderColor = ThemeTokens.Color.border.cgColor
        revealHeaderButton.accessibilityLabel = "显示标题栏"
        revealHeaderButton.accessibilityIdentifier = Self.revealHeaderAccessibilityIdentifier
        revealHeaderButton.isHidden = true
        revealHeaderButton.translatesAutoresizingMaskIntoConstraints = false
        revealHeaderButton.addTarget(self, action: #selector(revealHeader), for: .touchUpInside)
    }

    /// Listens for the page's own `fullscreen` calls. Selector-based
    /// observers unregister with the controller, and `object` keeps another
    /// web view's switch from moving this panel.
    func observeRuntimeFullscreen() {
        guard let pageWebView else { return }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(runtimeFullscreenDidChange(_:)),
            name: .webBridgeKitFullscreenChanged,
            object: pageWebView
        )
        // Coming back to the foreground, UIKit does not always ask about the
        // status bar again on its own; a page that is still fullscreen then
        // kept a status bar the system had put back.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationBecameActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
    }

    @objc func runtimeFullscreenDidChange(_ notification: Notification) {
        guard let enabled = notification.userInfo?["enabled"] as? Bool else { return }
        applyRuntimeFullscreen(enabled)
    }

    @objc private func applicationBecameActive() {
        refreshStatusBarAppearance()
    }

    /// What the page's `fullscreen({ enabled })` means for this panel.
    ///
    /// The status bar is not asked about here: `prefersStatusBarHidden`
    /// reads `presentation`, which only `settle` changes, and `settle` asks
    /// once the presentation is the new one.
    func applyRuntimeFullscreen(_ enabled: Bool) {
        guard enabled != runtimeFullscreenEnabled else { return }
        runtimeFullscreenEnabled = enabled
        if enabled {
            detentBeforeRuntimeFullscreen = presentation
            setHeaderHidden(true)
            settle(expanded: true, releaseVelocityY: 0)
            UIAccessibility.post(notification: .screenChanged, argument: revealHeaderButton)
        } else {
            setHeaderHidden(false)
            let returnToFullscreen = detentBeforeRuntimeFullscreen == .fullscreen
            detentBeforeRuntimeFullscreen = nil
            settle(expanded: returnToFullscreen, releaseVelocityY: 0)
            UIAccessibility.post(notification: .layoutChanged, argument: nil)
        }
    }

    /// The edge control: puts the header back within reach. The page still
    /// believes it is fullscreen — its own exit brings the panel back to its
    /// detent — so this only changes what is on screen.
    @objc func revealHeader() {
        setHeaderHidden(false)
        view.layoutIfNeeded()
        UIAccessibility.post(notification: .layoutChanged, argument: header)
    }

    /// The host brought a fullscreen page off the full detent. The container
    /// is what decides: the page's fullscreen ends with it.
    func runtimeFullscreenEndedByHost() {
        runtimeFullscreenEnabled = false
        detentBeforeRuntimeFullscreen = nil
        setHeaderHidden(false)
        UIAccessibility.post(notification: .layoutChanged, argument: nil)
        announceFullscreenChange(enabled: false)
    }

    /// Tells the page. The status bar was already asked about by `settle`.
    func announceFullscreenChange(enabled: Bool) {
        if let onHostFullscreenChange {
            onHostFullscreenChange(enabled)
            return
        }
        pageBridge?.sendFullscreenChange(enabled: enabled, source: .host)
    }

    /// `true`: the header leaves the layout and the page starts at the safe
    /// area; `false`: the page starts under the header again.
    private func setHeaderHidden(_ hidden: Bool) {
        header.isHidden = hidden
        revealHeaderButton.isHidden = !hidden
        headerBottomConstraint?.isActive = !hidden
        pageTopToSafeAreaConstraint?.isActive = hidden
    }
}
