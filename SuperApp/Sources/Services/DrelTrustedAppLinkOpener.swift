import Foundation
import UIKit
import WebBridgeKit

/// A URL claimed by a registered HTML app.
struct DrelTrustedAppClaim: Equatable {
    let manifest: HTMLAppManifest
    let route: String
    let parameters: [String: String]
}

/// Opens URLs whose origin is claimed by a registered HTML app through the
/// immersive app path. Plain browser tabs never receive these URLs.
enum DrelTrustedAppLinkOpener {
    /// Returns the registered app that owns the URL's exact origin, together
    /// with the route and query parameters needed to open it as an app.
    static func trustedAppClaiming(
        url: URL,
        registry: HTMLAppTrustRegistry = HTMLAppRuntimeCenter.shared.trustRegistry
    ) -> DrelTrustedAppClaim? {
        guard let documentOrigin = HTMLAppOrigin.canonicalOrigin(forDocumentURL: url) else { return nil }
        guard let manifest = registry.registeredManifests().first(where: { manifest in
            manifest.allowedOrigins.compactMap(HTMLAppOrigin.canonicalDeclaredOrigin).contains(documentOrigin)
        }) else { return nil }

        let route = url.path.isEmpty ? "/" : url.path
        guard manifest.allows(route: route) else { return nil }

        var parameters: [String: String] = [:]
        if let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems {
            for item in queryItems {
                parameters[item.name] = item.value ?? ""
            }
        }
        return DrelTrustedAppClaim(manifest: manifest, route: route, parameters: parameters)
    }

    /// Opens the claimed app through the standard immersive resolver.
    static func open(
        _ claim: DrelTrustedAppClaim,
        from presenter: UIViewController,
        source: HTMLAppLaunchSource,
        sourceID: String,
        registry: HTMLAppTrustRegistry = HTMLAppRuntimeCenter.shared.trustRegistry
    ) {
        Task { @MainActor in
            guard let slotOwner = DrelHTMLAppLaunchSupport.acquireLaunchSlot(
                appID: claim.manifest.appID,
                route: claim.route,
                parameters: claim.parameters,
                sourceID: sourceID
            ) else { return }
            defer { DrelHTMLAppLaunchSupport.releaseLaunchSlot(owner: slotOwner) }

            do {
                let target = try await DrelHTMLAppLaunchSupport.resolveWithColdStartGate {
                    try DrelHTMLAppLaunchSupport.makeResolver(trustRegistry: registry).resolve(
                        appID: claim.manifest.appID,
                        route: claim.route,
                        parameters: claim.parameters,
                        source: source,
                        networkPolicy: DrelHTMLAppLaunchSupport.networkPolicy
                    )
                }
                let diagnostics = OfflineAppDiagnosticsCoordinator.recordLaunchSuccess(
                    target,
                    source: sourceID
                )
                DrelHTMLAppLaunchSupport.presentImmersive(
                    target,
                    diagnostics: diagnostics,
                    from: presenter
                )
            } catch {
                OfflineAppDiagnosticsCoordinator.recordLaunchResolutionFailure(
                    appID: claim.manifest.appID,
                    source: sourceID,
                    error: error
                )
            }
        }
    }

    /// Returns true when the URL was claimed and the app launch started.
    @discardableResult
    static func openIfClaimed(
        url: URL,
        from presenter: UIViewController,
        source: HTMLAppLaunchSource,
        sourceID: String,
        registry: HTMLAppTrustRegistry = HTMLAppRuntimeCenter.shared.trustRegistry
    ) -> Bool {
        guard let claim = trustedAppClaiming(url: url, registry: registry) else { return false }
        open(
            claim,
            from: presenter,
            source: source,
            sourceID: sourceID,
            registry: registry
        )
        return true
    }
}
