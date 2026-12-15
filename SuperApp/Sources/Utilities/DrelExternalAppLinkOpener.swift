import Foundation
import os
import UIKit
import WebBridgeKit

/// The single entry for opening a `drel://app?...` external launch link from
/// any surface (open-url handoff, push message URL, message detail links).
/// Only registered (gateway-signed) apps open; everything else fails closed
/// with an explanation alert and never touches a browser.
private let appLinkLog = OSLog(subsystem: Bundle.main.bundleIdentifier ?? "Drel", category: "app-link")

enum DrelExternalAppLinkOpener {

    private static let log = OSLog(subsystem: Bundle.main.bundleIdentifier ?? "Drel", category: "app-link")

    /// Returns true when the URL was recognized as a drel app link (opened or
    /// fail-closed). False means the caller should keep its normal handling.
    @discardableResult
    static func openIfAppLink(_ url: URL, from viewController: UIViewController?) -> Bool {
        guard url.scheme?.lowercased() == "drel", url.host?.lowercased() == "app" else {
            return false
        }
        guard let link = DrelExternalAppLink.parse(url) else {
            presentAlert(title: "链接无效", message: "这个应用链接缺少 app_id，无法打开。", from: viewController)
            return true
        }
        open(link, from: viewController)
        return true
    }

    static func open(_ link: DrelExternalAppLink, from viewController: UIViewController?) {
        let registry = HTMLAppRuntimeCenter.shared.trustRegistry
        // Fail closed: only apps already trusted on this device open from an
        // external link; unregistered IDs get an explanation, not a browser.
        guard let manifest = registry.manifest(for: link.appID) else {
            os_log("app-link %{public}@: not in the trust registry, showing the fallback sheet", log: Self.log, type: .error, link.appID)
            DrelAppOpenFallback.presentCannotOpen(.untrustedRoute(appID: link.appID), from: viewController)
            return
        }

        #if DREL_V2_MANAGED_ACTIONS_ONLY
        let route = (link.route?.isEmpty == false ? link.route : nil)
            ?? URL(string: manifest.startURL)?.path
            ?? manifest.routes.first ?? "/"
        #else
        let route = (link.route?.isEmpty == false ? link.route : nil) ?? manifest.routes.first ?? "/"
        #endif
        Task { @MainActor in
            guard let slotOwner = DrelHTMLAppLaunchSupport.acquireLaunchSlot(appID: link.appID, route: route, parameters: link.parameters, sourceID: "externalLink") else {
                os_log("app-link %{public}@: no launch slot (one is already held), doing nothing", log: Self.log, type: .error, link.appID)
                return
            }
            os_log("app-link %{public}@ route %{public}@: resolving", log: Self.log, type: .default, link.appID, route)
            defer { DrelHTMLAppLaunchSupport.releaseLaunchSlot(owner: slotOwner) }
            do {
                let target = try await DrelHTMLAppLaunchSupport.resolveWithColdStartGate {
                    try DrelHTMLAppLaunchSupport.makeResolver(trustRegistry: registry).resolve(
                        appID: link.appID,
                        route: route,
                        parameters: link.parameters,
                        source: .direct,
                        networkPolicy: DrelHTMLAppLaunchSupport.networkPolicy
                    )
                }
                let diagnostics = OfflineAppDiagnosticsCoordinator.recordLaunchSuccess(target, source: "externalLink")
                #if DREL_V2_MANAGED_ACTIONS_ONLY
                // The signed manifest, validated route, action declaration and
                // foreground gesture checks are the same as an in-app launch.
                var payload = target.context.bridgePayload
                payload["webbridgekitOfflineMode"] = target.offlineMode.rawValue
                payload["webbridgekitPageURL"] = target.pageURL.absoluteString
                let params = WebBrowserParams(
                    displayMode: .immersive,
                    hideNavigationBar: true,
                    hideStatusBar: true,
                    hideTabBar: true,
                    payload: payload,
                    offlineFallbackURL: target.pageURL,
                    offlineDiagnostics: diagnostics,
                    useManifestLoader: false,
                    preferCachedContent: target.offlineMode == .partial
                )
                let oauthContext = DrelOAuthLaunchIntegration.prepareLaunch(
                    target,
                    gatewayIdentity: HTMLAppRuntimeCenter.shared.gatewayIdentity
                )
                WebBrowserManager.shared.openBrowser(
                    url: target.loaderURL,
                    params: params,
                    from: viewController
                ) { _ in
                    DrelOAuthBridgeInstaller.attachIfPossible(context: oauthContext)
                }
                #else
                os_log("app-link %{public}@: resolved, opening the immersive browser", log: Self.log, type: .default, link.appID)
                // Earlier trains keep the external link's bridge-free contract.
                let params = DrelMessageOpenPolicy.browserParams(
                    for: target.containerOnlyURL,
                    mode: .immersive,
                    payload: nil,
                    offlineFallbackURL: target.pageURL,
                    offlineDiagnostics: diagnostics,
                    useManifestLoader: false,
                    preferCachedContent: false
                )
                WebBrowserManager.shared.openBrowser(url: target.containerOnlyURL, params: params, from: viewController)
                #endif
            } catch {
                os_log("app-link %{public}@: resolution failed: %{public}@", log: Self.log, type: .error, link.appID, error.localizedDescription)
                OfflineAppDiagnosticsCoordinator.recordLaunchResolutionFailure(
                    appID: link.appID,
                    source: "externalLink",
                    error: error
                )
                DrelAppOpenFallback.presentCannotOpen(
                    .resolution(appID: link.appID, message: error.localizedDescription),
                    from: viewController
                )
            }
        }
    }

    private static func presentAlert(title: String, message: String, from viewController: UIViewController?) {
        DispatchQueue.main.async {
            var presenter = viewController ?? UIApplication.shared.connectedScenes
                .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }
                .first
            while let presented = presenter?.presentedViewController { presenter = presented }
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "好", style: .default))
            presenter?.present(alert, animated: true)
        }
    }
}
