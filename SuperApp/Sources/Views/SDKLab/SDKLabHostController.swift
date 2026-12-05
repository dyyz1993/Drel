import SwiftUI
import WebBridgeKit
import UIKit

/// Hosts the SDK Lab in the app's navigation stack. The lab carries its own
/// navigation stack, so the host navigation bar stays hidden while it is on
/// screen; otherwise both bars show the same title.
final class SDKLabHostController: UIHostingController<SDKLabView> {
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }
}

/// Opens a lab example page in the host's native half-screen browser. The
/// examples live on the website under `/lab/examples/`; anything else is
/// refused, so the lab only ever presents pages it vouches for.
@MainActor
enum SDKLabExampleAppOpener {
    static func open(_ app: SDKLabExampleApp) {
        guard SDKLabBridgeHost.LabSite.isExampleURL(app.url),
              let presenter = topViewController() else { return }
        let params = WebBrowserParams(
            displayMode: .modal,
            modalSize: .half,
            customTitle: app.name,
            useManifestLoader: false
        )
        WebBrowserManager.shared.openBrowser(url: app.url, params: params, from: presenter)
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
