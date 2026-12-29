import Foundation
import UIKit
import WebBridgeKit

/// A notification is a hint, not an installer authorization. The signed
/// version-specific route has already passed the catalog's trust policy.
@MainActor
enum PrivateOfflineInstall {
    private static var installing = Set<String>()

    static func open(
        envelope: HTMLAppPushEnvelope, from root: UIViewController,
        launch: @escaping () -> Void
    ) {
        guard envelope.appID.hasPrefix("private."), envelope.route.hasPrefix("/bundles/") else {
            launch()
            return
        }
        guard let manifest = HTMLAppRuntimeCenter.shared.trustRegistry.manifest(for: envelope.appID),
              envelope.isValid(for: manifest), isTrustedRelease(manifest) else {
            HUDService.shared.showInfo(withStatus: "请先切换到已配对的私有应用网关")
            return
        }
        let cache = manifest.effectiveOfflineCache
        if let current = try? HTMLAppOfflinePackageLocator().installedPackage(appID: manifest.appID),
           current.version == cache.version, current.resourceManifestSHA256 == cache.resourceManifestSHA256 {
            launch()
            return
        }
        guard !installing.contains(manifest.appID) else { return }
        let host = URL(string: manifest.startURL)?.host ?? ""
        let alert = UIAlertController(
            title: "安装离线网页应用？",
            message: "\(manifest.name) · v\(cache.version)\n\(host)\n将下载并校验网页资源，成功后打开。只安装你信任的内容。",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "安装并打开", style: .default) { _ in
            Task { @MainActor in await install(manifest, launch: launch) }
        })
        var presenter = root
        while let visible = presenter.presentedViewController { presenter = visible }
        presenter.present(alert, animated: true)
    }

    private static func isTrustedRelease(_ manifest: HTMLAppManifest) -> Bool {
        guard let gateway = HTMLAppGatewayRegistry(officialGateway: DrelGatewayConfiguration.official).activeGateway(),
              let configuration = SelfHostedPushConfiguration.load(),
              configuration.appGatewayID == gateway.id, configuration.serverURL == gateway.baseURL,
              manifest.allowedOrigins == [gateway.baseURL], manifest.capabilities.isEmpty,
              manifest.capabilitiesV2.isEmpty, manifest.effectiveOfflineCache.isStrongOfflineEligible,
              HTMLAppRuntimeCenter.shared.trustRegistry.manifest(for: manifest.appID) == manifest,
              let verify = HTMLAppGatewayOnboardingService.offlineFallbackSignatureVerifier(
                publicKeyID: gateway.publicKeyID, publicKey: gateway.publicKey
              ) else { return false }
        return verify(manifest)
    }

    private static func install(_ manifest: HTMLAppManifest, launch: @escaping () -> Void) async {
        guard isTrustedRelease(manifest), installing.insert(manifest.appID).inserted else { return }
        defer { installing.remove(manifest.appID) }
        do {
            let installed = try await HTMLAppOfflinePackageInstaller().install(appManifest: manifest)
            guard isTrustedRelease(manifest), installed.version == manifest.effectiveOfflineCache.version,
                  installed.resourceManifestSHA256 == manifest.effectiveOfflineCache.resourceManifestSHA256 else {
                HUDService.shared.showInfo(withStatus: "应用版本或网关已改变，请在应用中心重新打开")
                return
            }
            NotificationCenter.default.post(name: .htmlAppPushDidActivate, object: nil, userInfo: ["appID": manifest.appID])
            launch()
        } catch {
            HUDService.shared.showInfo(withStatus: "下载或校验失败，原离线包未替换。请在应用中心重试。")
        }
    }
}
