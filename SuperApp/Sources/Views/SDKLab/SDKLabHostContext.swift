import Foundation
import WebBridgeKit

// Keep the catalogue Foundation-only so site tools can export the same interfaces.
extension SDKLabVersion {
    static var current: SDKLabVersion {
        let info = Bundle.main.infoDictionary ?? [:]
        return SDKLabVersion(
            appVersion: info["CFBundleShortVersionString"] as? String ?? "?",
            build: info["CFBundleVersion"] as? String ?? "?",
            sdkVersion: DrelWebRuntimeContract.bridgeProtocolVersion
        )
    }
}

/// Values the host hands the lab page so an interface can run without the
/// user typing a secret or an ID: the device's own push key and the apps
/// registered on this phone. The page shows the key masked and never sends
/// it back through the `tap` channel, so it stays out of the call log.
///
/// Pure: everything it reads is injected, so the rules are unit-testable
/// without a registered device.
enum SDKLabHostContext {
    /// One registered app the "在 Drel 里打开" buttons may target.
    struct App: Codable, Equatable {
        let id: String
        let name: String
        let startURL: String
        /// Present when the app declares an offline package; the offline
        /// button needs its manifest URL and digest.
        let offlineVersion: String?
        let offlineManifestURL: String?
        let offlineManifestSHA256: String?
        let route: String?

        init(manifest: HTMLAppManifest) {
            id = manifest.appID
            name = manifest.name
            startURL = manifest.startURL
            let cache = manifest.effectiveOfflineCache
            if let url = cache.resourceManifestURL, !url.isEmpty,
               let digest = cache.resourceManifestSHA256, !digest.isEmpty {
                offlineVersion = cache.version
                offlineManifestURL = url
                offlineManifestSHA256 = digest
            } else {
                offlineVersion = nil
                offlineManifestURL = nil
                offlineManifestSHA256 = nil
            }
            route = manifest.routes.first
        }
    }

    struct Dependencies {
        var pushIdentity: () -> String?
        var pushBaseURL: () -> String
        var registeredApps: () -> [App]

        init(
            pushIdentity: @escaping () -> String?,
            pushBaseURL: @escaping () -> String,
            registeredApps: @escaping () -> [App]
        ) {
            self.pushIdentity = pushIdentity
            self.pushBaseURL = pushBaseURL
            self.registeredApps = registeredApps
        }

        @MainActor
        static var live: Dependencies {
            Dependencies(
                // Read-only: never creates or migrates a push identity.
                pushIdentity: { OfficialPushIdentityStore.shared.currentIfAvailable() },
                pushBaseURL: { DrelGatewayConfiguration.official.baseURL },
                registeredApps: {
                    HTMLAppRuntimeCenter.shared.trustRegistry.registeredManifests()
                        .filter { $0.signature != nil }
                        .map(App.init(manifest:))
                        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                }
            )
        }
    }

    /// The JSON the page receives with every `prepare`. `pushKey` is nil when
    /// the device has no push address; the page then disables the server
    /// buttons and says why.
    static func payload(for interfaceID: String, using dependencies: Dependencies) -> String {
        let key = dependencies.pushIdentity() ?? ""
        let base = dependencies.pushBaseURL().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let apps = dependencies.registeredApps()
        var object: [String: Any] = [
            "interface": interfaceID,
            "apps": apps.map { app in
                var row: [String: Any] = ["id": app.id, "name": app.name, "startURL": app.startURL]
                if let route = app.route { row["route"] = route }
                if let version = app.offlineVersion, let url = app.offlineManifestURL, let digest = app.offlineManifestSHA256 {
                    row["offline"] = ["version": version, "resourceManifestURL": url, "resourceManifestSHA256": digest]
                }
                return row
            },
            // The interface's preconditions travel with every prepare so the
            // page can draw the same notice as the native callout. The detail
            // page draws the callout itself above the device card, so it
            // tells the page not to repeat it.
            "preconditions": (SDKLabPreconditions.table[interfaceID] ?? []).map(\.jsonObject),
            "preconditionsSurface": "native",
        ]
        // The key only goes to the four interfaces that call the server with
        // it; nothing else on the page can read it.
        if !key.isEmpty, needsPushKey(interfaceID) {
            object["pushKey"] = key
            object["pushBaseURL"] = base
        }
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    static func needsPushKey(_ interfaceID: String) -> Bool {
        ["push", "bark-push", "approval-status", "approval-response"].contains(interfaceID)
    }
}
