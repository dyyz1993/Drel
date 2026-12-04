import SwiftUI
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
