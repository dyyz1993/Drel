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
        WebCaptureHandler.annotationEditor = { image, finish in
            guard let presenter = topViewController() else { finish(nil); return }
            let editor = ScreenshotAnnotationViewController(image: image, onFinish: finish)
            editor.modalPresentationStyle = .fullScreen
            presenter.present(editor, animated: true)
        }
    }
}
