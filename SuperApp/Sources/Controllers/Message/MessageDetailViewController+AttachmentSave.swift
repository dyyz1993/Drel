import UIKit
import Photos
import WebBridgeKit

/// Saving a message's picture to the photo library. Lives apart from the
/// detail controller only because that file is at SwiftLint's 1000-line
/// limit; nothing here is specific to another feature.
extension MessageDetailViewController {

    func presentAttachmentSaveMenu(for image: UIImage) {
        let alert = UIAlertController(
            title: L10n.tr("message.detail.media.actions_title"),
            message: L10n.tr("message.detail.media.actions_message"),
            preferredStyle: .actionSheet
        )
        alert.addAction(UIAlertAction(title: L10n.tr("message.detail.media.save"), style: .default) { [weak self] _ in
            self?.saveAttachmentToPhotoLibrary(image)
        })
        alert.addAction(UIAlertAction(title: L10n.tr("common.cancel"), style: .cancel))
        if let popover = alert.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        }
        present(alert, animated: true)
    }

    func saveAttachmentToPhotoLibrary(_ image: UIImage) {
        let authorization = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        switch authorization {
        case .authorized, .limited:
            writeAttachmentToPhotoLibrary(image)
        case .notDetermined:
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] status in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if status == .authorized || status == .limited {
                        self.writeAttachmentToPhotoLibrary(image)
                    } else {
                        self.showPhotoLibrarySettingsGuide()
                    }
                }
            }
        case .denied, .restricted:
            showPhotoLibrarySettingsGuide()
        @unknown default:
            showAlert(title: L10n.tr("message.detail.media.save_unavailable_title"), message: L10n.tr("message.detail.media.save_unknown_message"))
        }
    }

    /// iOS only allows an app to open its own Settings page. That page is the
    /// supported recovery route after a user has denied the add-only photo
    /// permission; deep-linking into the Photos app or its privacy pane is not
    /// a public API and would be unreliable in App Review.
    private func showPhotoLibrarySettingsGuide() {
        let alert = UIAlertController(
            title: L10n.tr("message.detail.media.save_unavailable_title"),
            message: L10n.tr("message.detail.media.save_unavailable_message"),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(
            title: L10n.tr("message.detail.media.open_settings"),
            style: .default
        ) { _ in
            guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
            UIApplication.shared.open(url)
        })
        alert.addAction(UIAlertAction(title: L10n.tr("common.cancel"), style: .cancel))
        present(alert, animated: true)
    }

    private func writeAttachmentToPhotoLibrary(_ image: UIImage) {
        PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAsset(from: image)
        } completionHandler: { [weak self] success, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if success {
                    HUDService.shared.showSuccess(withStatus: L10n.tr("message.detail.media.save_success"))
                } else {
                    self.showAlert(title: L10n.tr("message.detail.media.save_failed_title"), message: error?.localizedDescription ?? L10n.tr("message.detail.media.save_failed_message"))
                }
            }
        }
    }
}
