import XCTest
import WebBridgeKit
@testable import Drel

final class SDKLabHostContextTests: XCTestCase {
    private func manifest(
        _ appID: String,
        name: String,
        offline: Bool = false
    ) -> HTMLAppManifest {
        HTMLAppManifest(
            appID: appID,
            name: name,
            startURL: "https://drel.app/test/\(appID)/index.html",
            allowedOrigins: ["https://drel.app"],
            capabilities: [],
            routes: ["/test/\(appID)/index.html"],
            cache: HTMLAppCachePolicy(
                strategy: offline ? .manifest : .networkOnly,
                version: offline ? "11" : "1",
                persistent: offline,
                resourceManifestURL: offline ? "https://drel.app/test/\(appID)/package.json" : nil,
                resourceManifestSHA256: offline ? "abc123" : nil
            )
        )
    }

    private func dependencies(key: String?, apps: [SDKLabHostContext.App] = []) -> SDKLabHostContext.Dependencies {
        SDKLabHostContext.Dependencies(
            pushIdentity: { key },
            pushBaseURL: { "https://api.drel.app/" },
            registeredApps: { apps }
        )
    }

    private func object(_ json: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    // MARK: - The push key

    func testPushKeyReachesOnlyTheServerInterfaces() throws {
        let key = "yfkp7esct2xead7d"
        for id in ["push", "bark-push", "approval-status", "approval-response"] {
            let payload = try object(SDKLabHostContext.payload(for: id, using: dependencies(key: key)))
            XCTAssertEqual(payload["pushKey"] as? String, key, id)
            XCTAssertEqual(payload["pushBaseURL"] as? String, "https://api.drel.app", "trailing slash removed")
        }
        // Every other interface — and especially anything a page could read
        // by accident — gets no key at all.
        for interface in SDKLabCatalog.interfaces() where !SDKLabHostContext.needsPushKey(interface.id) {
            let payload = try object(SDKLabHostContext.payload(for: interface.id, using: dependencies(key: key)))
            XCTAssertNil(payload["pushKey"], "\(interface.id) must not see the push key")
        }
    }

    func testUnregisteredDeviceSendsNoKey() throws {
        let payload = try object(SDKLabHostContext.payload(for: "push", using: dependencies(key: nil)))
        XCTAssertNil(payload["pushKey"])
        XCTAssertNil(payload["pushBaseURL"])
        XCTAssertEqual(payload["interface"] as? String, "push")
    }

    // MARK: - Registered apps

    func testAppsListCarriesNameStartURLAndRoute() throws {
        let app = SDKLabHostContext.App(manifest: manifest("dev.drel.action-demo", name: "Drel Action Demo"))
        let payload = try object(SDKLabHostContext.payload(for: "route", using: dependencies(key: nil, apps: [app])))
        let apps = try XCTUnwrap(payload["apps"] as? [[String: Any]])
        XCTAssertEqual(apps.count, 1)
        XCTAssertEqual(apps[0]["id"] as? String, "dev.drel.action-demo")
        XCTAssertEqual(apps[0]["name"] as? String, "Drel Action Demo")
        XCTAssertEqual(apps[0]["startURL"] as? String, "https://drel.app/test/dev.drel.action-demo/index.html")
        XCTAssertEqual(apps[0]["route"] as? String, "/test/dev.drel.action-demo/index.html")
        XCTAssertNil(apps[0]["offline"], "an app without an offline package declares none")
    }

    func testOfflineAppCarriesItsManifestAndDigest() throws {
        let app = SDKLabHostContext.App(manifest: manifest("dev.gyro.offline", name: "陀螺仪躲避", offline: true))
        let payload = try object(SDKLabHostContext.payload(for: "offline", using: dependencies(key: nil, apps: [app])))
        let apps = try XCTUnwrap(payload["apps"] as? [[String: Any]])
        let offline = try XCTUnwrap(apps[0]["offline"] as? [String: Any])
        XCTAssertEqual(offline["version"] as? String, "11")
        XCTAssertEqual(offline["resourceManifestURL"] as? String, "https://drel.app/test/dev.gyro.offline/package.json")
        XCTAssertEqual(offline["resourceManifestSHA256"] as? String, "abc123")
    }

    func testOfflineAppWithAMissingDigestIsNotOfferedAsOffline() throws {
        // A manifest URL without a digest cannot be verified, so the offline
        // button must not offer it.
        let incomplete = HTMLAppManifest(
            appID: "app.broken",
            name: "broken",
            startURL: "https://drel.app/broken/index.html",
            allowedOrigins: ["https://drel.app"],
            capabilities: [],
            routes: [],
            cache: HTMLAppCachePolicy(
                strategy: .manifest, version: "1", persistent: true,
                resourceManifestURL: "https://drel.app/broken/package.json"
            )
        )
        let app = SDKLabHostContext.App(manifest: incomplete)
        let payload = try object(SDKLabHostContext.payload(for: "offline", using: dependencies(key: nil, apps: [app])))
        let apps = try XCTUnwrap(payload["apps"] as? [[String: Any]])
        XCTAssertNil(apps[0]["offline"])
    }

    // MARK: - The catalogue and the page agree

    func testHostInterfacesHaveARegisteredAppAsTheirDefault() {
        // route / app-link / offline open a real app; their default IDs are
        // the demo apps the website ships, so the default tap is valid.
        let interfaces = SDKLabCatalog.interfaces()
        for (id, parameter, expected) in [("route", "appId", "dev.drel.action-demo"),
                                          ("app-link", "app_id", "dev.drel.action-demo")] {
            let interface = interfaces.first { $0.id == id }
            let value = interface?.parameters.first { $0.name == parameter }?.defaultValue
            XCTAssertEqual(value, expected, id)
        }
    }

    func testServerInterfacesDefaultToAValidRequest() {
        // The server buttons build their request from the parameters; every
        // one they read has to have a default so the default tap is valid.
        let interfaces = SDKLabCatalog.interfaces()
        let push = interfaces.first { $0.id == "push" }
        XCTAssertEqual(push?.parameters.first { $0.name == "title" }?.defaultValue, "SDK 体验室测试")
        XCTAssertNotNil(push?.parameters.first { $0.name == "device_key" }?.defaultValue)
        let status = interfaces.first { $0.id == "approval-status" }
        XCTAssertEqual(status?.parameters.first { $0.name == "requestId" }?.defaultValue, "approval-42")
    }
}
