import UIKit
import SwiftUI
import WebBridgeKit

extension AppDelegate {
    static func configureRuntimePresenters() {
        HTMLAppHostUI.settingsViewControllerProvider = SuperAppHTMLAppSettingsProvider.shared
        DrelOfflineDiagnostics.presentationProvider = { hostViewController, appID in
            hostViewController.navigationController?.setNavigationBarHidden(false, animated: false)
            let diagnosticsController = UIHostingController(
                rootView: OfflineAppHealthView()
            )
            diagnosticsController.title = "离线应用诊断 · \(appID)"
            diagnosticsController.hidesBottomBarWhenPushed = true
            hostViewController.navigationController?.pushViewController(
                diagnosticsController,
                animated: true
            )
        }
        Self.configureHomeScreenPresenter()
        Self.configurePermissionCenterOpener()
        Self.syncRuntimeGatewayIdentity()
    }

    /// 授权面板快捷入口：从面板跳到该应用的权限与能力页。全屏推入，
    /// 不落 tab 栏（与权限页验收要求一致）。
    private static func configurePermissionCenterOpener() {
        HTMLAppPermissionPromptPresenter.permissionCenterOpener = { appID in
            DispatchQueue.main.async {
                guard let presenter = topMostViewController() else { return }
                let center = PWAPermissionCenterViewController(appID: appID)
                center.hidesBottomBarWhenPushed = true
                if let nav = presenter.navigationController {
                    nav.pushViewController(center, animated: true)
                } else {
                    let nav = UINavigationController(rootViewController: center)
                    nav.modalPresentationStyle = .fullScreen
                    presenter.present(nav, animated: true)
                }
            }
        }
    }

    /// 启动时把已激活网关身份同步给运行时。
    ///
    /// 此前 gatewayIdentity 只在打开应用中心/权限中心时才被赋值，导致商店构建
    /// 冷启动后它仍是空字符串；此时 Bridge 调用受保护能力会在
    /// `permissionSubject` 处判为「未配置可信网关」直接拒绝 —— 授权根本没机会
    /// 落账，表现为「始终允许」活不过杀掉重开（2026-10-22 用户实测）。
    private static func syncRuntimeGatewayIdentity() {
        let runtime = HTMLAppRuntimeCenter.shared
        let registry = HTMLAppGatewayRegistry(officialGateway: DrelGatewayConfiguration.official)
        if let active = registry.activeGateway() {
            runtime.gatewayIdentity = "\(active.id)#\(active.publicKeyID ?? "unsigned")"
        }
    }

    /// Wires the SDK's trusted add-to-home action to Drel's own app catalog.
    /// JavaScript cannot choose an arbitrary URL; the provider re-resolves the
    /// document back to the registered manifest whose own start directory (or
    /// a declared route) contains it, never a same-origin sibling such as the
    /// SDK Lab page; the activation store filters what appears on the grid.
    private static func configureHomeScreenPresenter() {
        let runtime = HTMLAppRuntimeCenter.shared
        WebBridgeHostCapabilityPolicy.homeScreenContextProvider = { documentURL, origin in
            guard let manifest = DrelHomeScreenScope.owner(
                of: documentURL, origin: origin,
                manifests: runtime.trustRegistry.registeredManifests(),
                isHostOwnedDocument: SDKLabBridgeHost.LabSite.isLabURL
            ) else { return nil }
            return HTMLAppHomeScreenTarget(
                manifest: manifest,
                documentURL: documentURL,
                origin: origin
            )
        }

        let activationStore = HTMLAppPushActivationStore()
        let metadataStore = HTMLAppPresentationMetadataStore()
        WebBridgeHostCapabilityPolicy.homeScreenPresenter = { target in
            if activationStore.contains(target.manifest.appID) {
                return .alreadyPresent
            }
            if target.manifest.webManifest != nil {
                let resolved = try await HTMLAppWebManifestAdapter().load(forTrustedParent: target.manifest)
                try metadataStore.set(resolved, for: target.manifest.appID)
            }
            activationStore.activate(target.manifest.appID)
            NotificationCenter.default.post(name: .htmlAppHomeScreenDidChange, object: target.manifest.appID)
            return .added
        }
        // 网页 `addToHomeScreen {placement:"phoneHomeScreen"}` 动作弹出
        // iPhone 主屏幕添加引导；从最顶层 VC 呈现，浏览器/应用中心同源。
        WebBridgeHostCapabilityPolicy.phoneHomeScreenGuidePresenter = { target in
            DispatchQueue.main.async {
                guard let presenter = Self.topMostViewController() else { return }
                PhoneHomeScreenGuidePresenter.present(from: presenter, manifest: target.manifest)
            }
        }
    }

    /// 全局 SDK 钩子弹窗用的最顶层 VC：跨 key window 沿 presented 链下探。
    private static func topMostViewController() -> UIViewController? {
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap({ $0.windows })
            .first(where: { $0.isKeyWindow }),
              let root = window.rootViewController else { return nil }
        var top = root
        while let presented = top.presentedViewController { top = presented }
        return top
    }
}
