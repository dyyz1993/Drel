//
//  DrelAppOpenFallbackTests.swift
//  DrelTests
//

import XCTest
import WebBridgeKit
@testable import Drel

final class DrelAppOpenFallbackTests: XCTestCase {
    private final class MemoryStorage: HTMLAppRuntimeStorage {
        private var values: [String: Data] = [:]
        func data(forKey key: String) -> Data? { values[key] }
        func set(_ data: Data?, forKey key: String) { values[key] = data }
    }

    // The host can already have VOT registered. Each test controls its own registry.
    private let registry = HTMLAppTrustRegistry(storage: MemoryStorage())

    private func makeManifest(appID: String, startURL: String, allowedOrigins: [String] = []) -> HTMLAppManifest {
        HTMLAppManifest(
            appID: appID,
            name: "Fallback App",
            startURL: startURL,
            allowedOrigins: allowedOrigins,
            capabilities: [],
            routes: ["/"],
            cache: HTMLAppCachePolicy(strategy: .networkOnly, version: "fallback-test", persistent: false)
        )
    }

    func testDeriveStartURLAcceptsValidPublicHosts() {
        XCTAssertEqual(DrelAppOpenFallback.deriveStartURL(fromAppID: "app.vot.19930810.xyz")?.absoluteString, "https://vot.19930810.xyz/")
        XCTAssertEqual(DrelAppOpenFallback.deriveStartURL(fromAppID: "app.example.com")?.absoluteString, "https://example.com/")
        XCTAssertEqual(DrelAppOpenFallback.deriveStartURL(fromAppID: "app.example.io")?.absoluteString, "https://example.io/")
        XCTAssertEqual(DrelAppOpenFallback.deriveStartURL(fromAppID: "APP.example.com")?.absoluteString, "https://example.com/")
    }

    func testDeriveStartURLRejectsInvalidHosts() {
        XCTAssertNil(DrelAppOpenFallback.deriveStartURL(fromAppID: "app.singlelabel"))
        XCTAssertNil(DrelAppOpenFallback.deriveStartURL(fromAppID: "app.dev.drel.example.com"))
        XCTAssertNil(DrelAppOpenFallback.deriveStartURL(fromAppID: "app.com.webbridgekit.example"))
        XCTAssertNil(DrelAppOpenFallback.deriveStartURL(fromAppID: "vot.19930810.xyz"))
        XCTAssertNil(DrelAppOpenFallback.deriveStartURL(fromAppID: "APP.DEV.DREL.x"))
        XCTAssertNil(DrelAppOpenFallback.deriveStartURL(fromAppID: "app.COM.WEBBRIDGEKIT.x"))
    }

    func testDeriveStartURLRejectsPrivateAndReservedHosts() {
        // Loopback, link-local (cloud metadata), RFC 1918, CGNAT, multicast,
        // .local mDNS and IPv6 literals must never become a fallback target.
        for appID in [
            "app.127.0.0.1", "app.169.254.169.254", "app.10.0.0.1", "app.192.168.1.1",
            "app.172.16.0.1", "app.172.31.255.254", "app.100.64.0.1", "app.224.0.0.1",
            "app.0.0.0.0", "app.printer.local", "app.localhost", "app.metadata.google.internal",
            "app.[::1]", "app.::1",
        ] {
            XCTAssertNil(
                DrelAppOpenFallback.deriveStartURL(fromAppID: appID),
                "\(appID) must not derive a fallback URL"
            )
        }
        // Public addresses stay allowed.
        XCTAssertNotNil(DrelAppOpenFallback.deriveStartURL(fromAppID: "app.8.8.8.8"))
        XCTAssertNotNil(DrelAppOpenFallback.deriveStartURL(fromAppID: "app.172.32.0.1"))
        XCTAssertNotNil(DrelAppOpenFallback.deriveStartURL(fromAppID: "app.100.63.0.1"))
    }

    func testDecideRejectsUserinfoAndPrivateURLsFromPayload() throws {
        let payload = PushPayload(userInfo: [
            "appId": "app.vot.19930810.xyz",
            "route": "/",
            "url": "https://vot.19930810.xyz@evil.example/steal",
            "title": "VOT",
        ])
        guard case .openInBrowser(let url, _) = DrelAppOpenFallback.decide(
            appID: "app.vot.19930810.xyz",
            route: "/",
            untrustedManifests: [],
            payload: payload,
            registry: registry
        ) else {
            return XCTFail("expected a browser fallback")
        }
        XCTAssertEqual(url.absoluteString, "https://vot.19930810.xyz/", "userinfo URL must be dropped, derivation wins")
    }

    /// "Add app by address" is user-initiated, so it behaves like Safari:
    /// http and https on any host (including LAN) are accepted, while an
    /// embedded userinfo component that reads as one host but navigates to
    /// another is still rejected. Push-driven fallbacks stay strict above.
    func testUserProvidedRegistrationURLAcceptsLANAndPlainHTTP() {
        XCTAssertEqual(
            DrelAppOpenFallback.trustedUserProvidedURLForRegistration(from: "http://192.168.1.10:8080/index.html")?.absoluteString,
            "http://192.168.1.10:8080/index.html"
        )
        XCTAssertEqual(
            DrelAppOpenFallback.trustedUserProvidedURLForRegistration(from: "http://nas.local:5000/")?.absoluteString,
            "http://nas.local:5000/"
        )
        XCTAssertEqual(
            DrelAppOpenFallback.trustedUserProvidedURLForRegistration(from: "http://127.0.0.1:9000/")?.absoluteString,
            "http://127.0.0.1:9000/"
        )
        XCTAssertEqual(
            DrelAppOpenFallback.trustedUserProvidedURLForRegistration(from: "HTTPS://Example.com/Path")?.absoluteString,
            "HTTPS://Example.com/Path",
            "upper-case input is accepted; URL keeps its original spelling"
        )
        XCTAssertNil(DrelAppOpenFallback.trustedUserProvidedURLForRegistration(from: "https://user:pw@example.com/"))
        XCTAssertNil(DrelAppOpenFallback.trustedUserProvidedURLForRegistration(from: "ftp://example.com/"))
        XCTAssertNil(DrelAppOpenFallback.trustedUserProvidedURLForRegistration(from: "file:///etc/hosts"))
        XCTAssertNil(DrelAppOpenFallback.trustedUserProvidedURLForRegistration(from: "not a url"))
    }

    /// The push-driven fallback keeps its strict public-HTTPS boundary: a
    /// remote push must not be able to aim the in-app browser at the device's
    /// LAN. A push carrying a LAN URL does not open anything from itself.
    func testPushFallbackStillRejectsLANURLs() {
        let payload = PushPayload(userInfo: [
            "appId": "app.example.com",
            "route": "/",
            "url": "http://192.168.1.10/admin",
            "title": "LAN push"
        ])
        let decision = DrelAppOpenFallback.decide(
            appID: "app.example.com",
            route: "/",
            untrustedManifests: [],
            payload: payload,
            registry: registry
        )
        guard case .openInBrowser(let url, _) = decision else {
            return XCTFail("expected derivation to answer the push")
        }
        XCTAssertEqual(url.absoluteString, "https://example.com/", "LAN push URL must be dropped, derivation wins")
    }

    func testDecidePrefersHTTPSURLFromPayload() {
        let payload = PushPayload(userInfo: [
            "appId": "app.vot.19930810.xyz",
            "route": "/",
            "url": "https://payload.example.com/start",
            "title": "Payload App"
        ])
        let decision = DrelAppOpenFallback.decide(
            appID: "app.vot.19930810.xyz",
            route: "/",
            untrustedManifests: [makeManifest(appID: "app.vot.19930810.xyz", startURL: "https://manifest.example.com/")],
            payload: payload,
            registry: registry
        )
        XCTAssertEqual(decision, .openInBrowser(URL(string: "https://payload.example.com/start")!, appName: "Payload App"))
    }

    func testRegisteredAppTakesPriorityOverUntrustedManifest() throws {
        let appID = "app.vot.19930810.xyz"
        let origin = "https://vot.19930810.xyz"
        let registered = makeManifest(appID: appID, startURL: origin + "/", allowedOrigins: [origin])
        try registry.register(registered)
        let decision = DrelAppOpenFallback.decide(
            appID: appID,
            route: "/",
            untrustedManifests: [makeManifest(appID: appID, startURL: "https://manifest.example.com/start")],
            payload: nil,
            registry: registry
        )
        XCTAssertEqual(decision, .openTrustedApp(DrelTrustedAppClaim(manifest: registered, route: "/", parameters: [:])))
    }

    func testDecidePrefersUntrustedManifestBeforeHostDerivation() {
        let decision = DrelAppOpenFallback.decide(
            appID: "app.vot.19930810.xyz",
            route: "/",
            untrustedManifests: [makeManifest(appID: "app.vot.19930810.xyz", startURL: "https://manifest.example.com/start")],
            payload: nil,
            registry: registry
        )
        XCTAssertEqual(decision, .openInBrowser(URL(string: "https://manifest.example.com/start")!, appName: "Fallback App"))
    }

    func testDecideDerivesStartURLWithoutUntrustedManifest() {
        let decision = DrelAppOpenFallback.decide(appID: "app.vot.19930810.xyz", route: "/", untrustedManifests: [], payload: nil, registry: registry)
        XCTAssertEqual(decision, .openInBrowser(URL(string: "https://vot.19930810.xyz/")!, appName: "app.vot.19930810.xyz"))
    }

    func testDecideDoesNotDeriveSelfHostedDevelopmentID() {
        let decision = DrelAppOpenFallback.decide(appID: "app.dev.drel.example.com", route: "/", untrustedManifests: [], payload: nil, registry: registry)
        XCTAssertEqual(decision, .cannotOpen(reason: .untrustedRoute(appID: "app.dev.drel.example.com")))
    }
}
