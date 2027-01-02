import UIKit
import WebBridgeKit

// Push-address surface of the app center: the derived URLs, copying, the
// usage sheet, and rotation. Kept out of the view controller file, which sits
// at its architecture-lint line baseline.
extension PWAAppCenterViewController {
    var pushServerURL: String {
        // Custom delivery is represented by its own persisted self-hosted
        // configuration. The official Drel address must never inherit a
        // legacy Bark/server preference.
        DrelGatewayConfiguration.official.baseURL
    }

    var pushURL: String {
        let channel = DrelPushChannelStore.shared.activeChannel(officialPushURL: officialPushURL)
        if !channel.isOfficial {
            return channel.pushURL
        }
        return officialPushURL
    }

    var officialPushURL: String {
        guard let officialPushIdentity, !officialPushIdentity.isEmpty else { return "" }
        let base = pushServerURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return "\(base)/\(officialPushIdentity)"
    }

    /// Copies the address and does nothing else: the button says "复制", so
    /// that is all it does. The usage sheet used to open on top of the
    /// confirmation, which read as "copy did not copy" (2027-01-02); the sheet
    /// has its own entry in the management menu and on the channel page.
    func copyPushURL() {
        guard homeViewModel.isPushReady, !pushURL.isEmpty else {
            HUDService.shared.showInfo(withStatus: "请先启用通知完成注册")
            return
        }
        UIPasteboard.general.string = pushURL
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        HUDService.shared.showSuccess(withStatus: "推送地址已复制")
    }

    /// The usage sheet for the address on the card: GET / POST / JSON / MCP
    /// samples, each with a copy and a real test send.
    func showPushUsageExamples() {
        guard homeViewModel.isPushReady, !pushURL.isEmpty else {
            HUDService.shared.showInfo(withStatus: "请先启用通知完成注册")
            return
        }
        let channel = DrelPushChannelStore.shared.activeChannel(officialPushURL: officialPushURL)
        PushExampleSheetViewController.present(from: self, channel: channel)
    }

    func showPushAddressManagement() {
        if DrelPushChannelStore.shared.isActiveSelfHosted(officialPushURL: officialPushURL) {
            navigationController?.pushViewController(SelfHostedPushConfigurationViewController(), animated: true)
            return
        }
        guard homeViewModel.isPushReady, let officialPushIdentity, !officialPushIdentity.isEmpty else {
            HUDService.shared.showInfo(withStatus: "推送地址尚未完成注册，请先启用通知完成授权")
            return
        }
        let sheet = UIAlertController(
            title: "推送地址管理",
            message: "推送标识是公开地址的一部分，不是登录密码。",
            preferredStyle: .actionSheet
        )
        sheet.addAction(UIAlertAction(title: "复制完整地址", style: .default) { [weak self] _ in
            self?.copyPushURL()
        })
        sheet.addAction(UIAlertAction(title: "复制推送标识", style: .default) { [weak self] _ in
            guard let self else { return }
            UIPasteboard.general.string = self.officialPushIdentity
            HUDService.shared.showSuccess(withStatus: "推送标识已复制")
        })
        sheet.addAction(UIAlertAction(title: "使用示例", style: .default) { [weak self] _ in
            self?.showPushUsageExamples()
        })
        sheet.addAction(UIAlertAction(title: "重新生成推送地址", style: .destructive) { [weak self] _ in
            self?.confirmPushAddressRotation()
        })
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let popover = sheet.popoverPresentationController,
           traitCollection.horizontalSizeClass == .regular {
            popover.sourceView = view
            popover.sourceRect = view.bounds
        }
        present(sheet, animated: true)
    }

    private func confirmPushAddressRotation() {
        let alert = UIAlertController(
            title: "重新生成推送地址？",
            message: "旧地址将停止向这台设备推送。请同步更新你的脚本、服务和网页。此操作无法撤销。",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "重新生成", style: .destructive) { [weak self] _ in
            self?.rotatePushAddress()
        })
        present(alert, animated: true)
    }

    private func rotatePushAddress() {
        guard let oldIdentity = officialPushIdentity else { return }
        homeViewModel.pushState = .registering

        let replaceLocalIdentity = { [weak self] in
            guard let self else { return }
            do {
                let successor = try OfficialPushIdentityStore.shared.reset()
                self.officialPushIdentity = successor
                UserDefaults.standard.set(false, forKey: self.pushRegistrationFlag)
                self.homeViewModel.pushURL = self.pushURL
                self.activateOfficialPush()
            } catch {
                self.homeViewModel.pushState = .recoverableError(error.localizedDescription)
            }
        }

        // Before notification permission/APNs registration there is no server
        // registration to revoke; rotating the local public identity is safe.
        guard UserDefaults.standard.bool(forKey: pushRegistrationFlag) else {
            replaceLocalIdentity()
            return
        }

        PushNotificationManager.shared.revokeOfficialPush(
            serverURL: pushServerURL,
            key: oldIdentity
        ) { [weak self] result in
            switch result {
            case .success:
                replaceLocalIdentity()
            case .failure(let error):
                self?.homeViewModel.pushState = .recoverableError(error.localizedDescription)
            }
        }
    }
}
