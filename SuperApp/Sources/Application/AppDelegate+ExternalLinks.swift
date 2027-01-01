import UIKit
import WebBridgeKit

extension AppDelegate {
    @objc func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        // `drel://` is Drel's single intentional external surface: launching a
        // REGISTERED HTML app (DrelExternalAppLink — never a raw web URL) and
        // routing deployment QR codes into the self-hosted import flow.
        if url.scheme?.lowercased() == "drel" {
            return handleDrelExternalURL(url)
        }

        // Drel 1.0 intentionally has no other external command/deep-link surface.
        // Its only web entry is the validated route received from an APNs
        // notification or a trusted gateway manifest. Keeping the legacy
        // WebBridgeKit scheme out of this Store build prevents arbitrary URLs
        // or command payloads from turning it into a generic browser.
        #if DREL_CONTAINER_ONLY
        return false
        #else
        if url.scheme == "webbridgekit" {
            // 解析真实的 URL
            // 假设格式为 webbridgekit://open?url=https%3A%2F%2Fgoogle.com
            if url.host == "open" {
                if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                   let queryItems = components.queryItems,
                   let targetURLString = queryItems.first(where: { $0.name == "url" })?.value,
                   let targetURL = URL(string: targetURLString) {

                    WebBrowserManager.shared.openBrowser(url: targetURL)
                    return true
                }
            } else if url.host == "tab" {
                // 切换 Tab
                if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                   let queryItems = components.queryItems,
                   let indexString = queryItems.first(where: { $0.name == "index" })?.value,
                   let index = Int(indexString),
                   let tabBarController = window?.rootViewController as? UITabBarController {

                    tabBarController.selectedIndex = index
                    return true
                }
            } else if url.host == "command" {
                // Handle webbridgekit://command/<token> — resolve token from server
                let tokenString = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                guard !tokenString.isEmpty else { return false }
                UIPasteboard.general.string = "webbridgekit://command/\(tokenString)"
                Task { @MainActor in
                    CommandHandler.shared.checkClipboardOnForeground()
                }
                return true
            } else if url.host == "runalltests" {
                #if !DREL_CONTAINER_ONLY
                if let tabBarController = window?.rootViewController as? UITabBarController,
                   let nav = tabBarController.viewControllers?[1] as? UINavigationController,
                   let testVC = nav.viewControllers.first as? ManifestTestCasesViewController {
                    tabBarController.selectedIndex = 1
                    // Use performSelector to avoid direct dependency if needed, but here it's fine
                    testVC.runAllTests()
                    return true
                }
                #endif
            }
        }

        return false
        #endif
    }

    // MARK: - drel:// external app link

    /// `drel://app?app_id=…&route=…&param_<name>=…` opens a gateway-signed
    /// registered HTML app — the app equivalent of a push launch. The separate
    /// `drel://open?url=https://…` form opens an ordinary HTTPS page in Drel's
    /// browser without granting registered-app bridge privileges.
    func handleDrelExternalURL(_ url: URL) -> Bool {
        markSceneLaunchDestination(true)
        if DrelExternalAppLink.parse(url) != nil {
            openExternalAppLinkFromHandoff(url)
            return true
        }

        switch url.host?.lowercased() {
        case "open":
            guard let targetURL = DrelExternalPageLink.destination(from: url) else {
                presentExternalURLAlert(
                    title: "链接无效",
                    message: "桌面入口只接受有效的 HTTPS 网页地址。"
                )
                return true
            }
            DrelFavoriteOpenPolicy.open(targetURL, from: window?.rootViewController)
            return true
        case "self-hosted-push", "managed-encrypted-push":
            // A deployment QR opened outside the in-app scanner. Keep the
            // payload on the clipboard and guide to the import UI instead of
            // silently auto-pairing from an opaque system handoff.
            UIPasteboard.general.string = url.absoluteString
            HUDService.shared.showSuccess(withStatus: "自托管配置码已复制，请在 设置 → 推送通道 粘贴导入")
            return true
        default:
            return false
        }
    }

    private func presentExternalURLAlert(title: String, message: String) {
        DispatchQueue.main.async { [weak self] in
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "好", style: .default))
            self?.window?.rootViewController?.present(alert, animated: true)
        }
    }

    private func openExternalAppLinkFromHandoff(_ url: URL) {
        guard let link = DrelExternalAppLink.parse(url) else { return }
        DrelExternalAppLinkOpener.open(link, from: window?.rootViewController)
    }
}
