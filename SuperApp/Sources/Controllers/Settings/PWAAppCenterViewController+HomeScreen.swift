import UIKit
import WebBridgeKit

// Home-grid membership of a registered app. Kept out of the view controller
// file, which sits at its architecture-lint line baseline.
extension PWAAppCenterViewController {
    /// Every app that was ever activated used to stay on the home grid for
    /// good: the store had `deactivate` but nothing called it. This is the
    /// way back for a tile a page added by mistake.
    func addHomeScreenRemovalAction(to alert: UIAlertController, for manifest: HTMLAppManifest) {
        guard receivedAppStore.contains(manifest.appID) else { return }
        alert.addAction(UIAlertAction(title: "从首页移除", style: .destructive) { [weak self] _ in
            self?.confirmHomeScreenRemoval(for: manifest)
        })
    }

    func showPhoneHomeScreenGuide(for manifest: HTMLAppManifest) {
        PhoneHomeScreenGuidePresenter.present(from: self, manifest: manifest)
    }

    private func confirmHomeScreenRemoval(for manifest: HTMLAppManifest) {
        let alert = UIAlertController(
            title: "从首页移除“\(manifest.name)”？",
            message: "之后可在应用中心重新添加到首页。",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "移除", style: .destructive) { [weak self] _ in
            self?.removeFromHomeScreen(manifest)
        })
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        // This runs as the app sheet's action handler, i.e. while that sheet
        // is still animating out; a presentation issued right now is dropped
        // by UIKit and the tile stays (device pass on build 178). Wait for the
        // dismissal transition, then present.
        if let transition = presentedViewController?.transitionCoordinator {
            transition.animate(alongsideTransition: nil) { [weak self] _ in
                self?.present(alert, animated: true)
            }
        } else {
            present(alert, animated: true)
        }
    }

    private func removeFromHomeScreen(_ manifest: HTMLAppManifest) {
        receivedAppStore.deactivate(manifest.appID)
        NotificationCenter.default.post(name: .htmlAppHomeScreenDidChange, object: manifest.appID)
        refreshAppsAfterPushActivation()
        HUDService.shared.showSuccess(withStatus: "已从首页移除")
    }
}
