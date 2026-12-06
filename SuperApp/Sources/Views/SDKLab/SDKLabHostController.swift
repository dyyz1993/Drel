import SwiftUI
import WebBridgeKit
import UIKit

/// Hosts the SDK Lab in the app's navigation stack. The lab carries its own
/// navigation stack, so the host navigation bar stays hidden while it is on
/// screen; otherwise both bars show the same title.
final class SDKLabHostController: UIHostingController<SDKLabView> {
    /// A panel over the lab (an example, a share sheet, a host alert) ends
    /// the fullscreen of the page underneath before it shows, so the lab's
    /// own navigation is back when the panel closes.
    override func present(
        _ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil
    ) {
        NotificationCenter.default.post(name: SDKLabViewModel.panelWillPresent, object: self)
        super.present(viewControllerToPresent, animated: flag, completion: completion)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }
}

/// The panel a lab example opens in: the 80% sheet by default, or full screen.
enum SDKLabExamplePresentation {
    case sheet, fullscreen
}

/// Opens a lab example page in the host's own draggable panel (80% sheet
/// that drags up to full screen). The examples live on the website under
/// `/lab/examples/`; anything else is refused, so the lab only ever presents
/// pages it vouches for.
@MainActor
enum SDKLabExampleAppOpener {
    static func open(_ app: SDKLabExampleApp, as presentation: SDKLabExamplePresentation = .sheet) {
        guard SDKLabBridgeHost.LabSite.isExampleURL(app.url),
              let presenter = topViewController() else { return }
        let controller = DrelHostPageViewController(
            document: DrelHostPageDocument(
                initialURL: app.url,
                // Every later navigation stays on the lab's own site and
                // inside its example pages; the panel never leaves them.
                allowsURL: { SDKLabBridgeHost.LabSite.isExampleURL($0) }
            ),
            title: app.name,
            presentation: presentation == .sheet ? .sheet : .fullscreen,
            onDismiss: {}
        )
        presenter.present(controller, animated: !UIAccessibility.isReduceMotionEnabled) {
            controller.didPresent()
        }
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
        guard let scene = scenes.first,
              let root = scene.keyWindow?.rootViewController else { return nil }
        return topViewController(from: root)
    }

    private static func topViewController(from viewController: UIViewController) -> UIViewController {
        if let presented = viewController.presentedViewController {
            return topViewController(from: presented)
        }
        if let navigation = viewController as? UINavigationController {
            return navigation.visibleViewController.map { topViewController(from: $0) } ?? navigation
        }
        if let tab = viewController as? UITabBarController {
            return tab.selectedViewController.map { topViewController(from: $0) } ?? tab
        }
        return viewController
    }
}
