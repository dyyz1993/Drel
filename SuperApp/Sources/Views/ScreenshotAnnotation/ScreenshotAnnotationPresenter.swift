import UIKit
import WebBridgeKit

/// Finds the view controller that should present the screenshot annotation
/// editor: the top-most one in the active window scene.
@MainActor
enum DrelCaptureEditorPresenter {
    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
        guard let scene = scenes.first,
              let root = scene.keyWindow?.rootViewController else { return nil }
        return topViewController(from: root)
    }

    private static func topViewController(from viewController: UIViewController) -> UIViewController {
        if let presented = viewController.presentedViewController { return topViewController(from: presented) }
        if let navigation = viewController as? UINavigationController {
            return navigation.visibleViewController.map { topViewController(from: $0) } ?? navigation
        }
        if let tab = viewController as? UITabBarController {
            return tab.selectedViewController.map { topViewController(from: $0) } ?? tab
        }
        return viewController
    }

    /// Installs the editor as the host's `captureScreenshot` annotation step.
    /// This is host UI, not a capability, so it is installed in every
    /// configuration (the SDK Lab exercises it in Debug too). Whether a page
    /// may call `captureScreenshot` at all is decided by the release allowlist.
    static func installAsCaptureEditor() {
        // Only the editor here. The action itself is allowlisted in
        // AppDelegate, *after* the managed-actions branch assigns the list —
        // an insert here ran before that assignment and was overwritten.
        WebCaptureHandler.annotatedEditor = { image, finish in
            guard let presenter = topViewController() else { finish(nil); return }
            let editor = ScreenshotAnnotationViewController(image: image, onFinish: finish)
            editor.modalPresentationStyle = .fullScreen
            presenter.present(editor, animated: true)
        }
        WebCaptureHandler.notesComposer = notesComposer
    }


    /// The look of the "notes under the picture" variant: system fonts on
    /// light paper in both appearances. A picture that gets sent must not turn
    /// dark because the sender's phone was, so the dynamic tokens are resolved
    /// once, for light.
    private static var notesComposer: WebCaptureNotesComposer {
        let light = UITraitCollection(userInterfaceStyle: .light)
        func fixed(_ color: UIColor) -> UIColor { color.resolvedColor(with: light) }
        return WebCaptureNotesComposer(style: .init(
            titleFont: .systemFont(ofSize: 13, weight: .semibold),
            bodyFont: .systemFont(ofSize: 15),
            numberFont: .systemFont(ofSize: 12.5, weight: .bold),
            paper: fixed(ThemeTokens.Color.cardBackground),
            ink: fixed(ThemeTokens.Color.text),
            secondary: fixed(ThemeTokens.Color.textSecondary),
            numberFill: ThemeTokens.Color.annotationMarker1,
            numberInk: ThemeTokens.Color.textOnColor,
            rule: fixed(ThemeTokens.Color.border),
            title: L10n.tr("annotation.notes.title"),
            numberPalette: ScreenshotAnnotationMarkers.palette
        ))
    }
}
