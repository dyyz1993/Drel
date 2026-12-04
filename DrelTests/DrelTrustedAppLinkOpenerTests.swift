import XCTest
import WebBridgeKit
@testable import Drel

final class DrelTrustedAppLinkOpenerTests: XCTestCase {
    private final class MemoryStorage: HTMLAppRuntimeStorage {
        var values: [String: Data] = [:]
        func data(forKey key: String) -> Data? { values[key] }
        func set(_ data: Data?, forKey key: String) { values[key] = data }
    }

    private let appID = "app.example.com"
    private let allowedOrigin = "https://example.com"

    private func makeRegistry() -> HTMLAppTrustRegistry {
        let registry = HTMLAppTrustRegistry(storage: MemoryStorage())
        try? registry.register(makeManifest())
        return registry
    }

    private func makeManifest() -> HTMLAppManifest {
        HTMLAppManifest(
            appID: appID,
            name: "Example",
            startURL: "\(allowedOrigin)/index.html",
            allowedOrigins: [allowedOrigin],
            capabilities: [],
            routes: ["/", "/index.html", "/reports/:id"],
            cache: HTMLAppCachePolicy(strategy: .networkOnly, version: "1", persistent: false)
        )
    }

    func testClaimsExactOriginRouteAndQueryParameters() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/reports/42?tab=summary&verbose=1"))
        let claim = try XCTUnwrap(
            DrelTrustedAppLinkOpener.trustedAppClaiming(url: url, registry: makeRegistry())
        )
        XCTAssertEqual(claim.manifest.appID, appID)
        XCTAssertEqual(claim.route, "/reports/42")
        XCTAssertEqual(claim.parameters["tab"], "summary")
        XCTAssertEqual(claim.parameters["verbose"], "1")
    }

    func testDoesNotClaimSubdomainPortOrSchemeMismatches() throws {
        let registry = makeRegistry()
        let subdomain = try XCTUnwrap(URL(string: "https://sub.example.com/reports/42"))
        let port = try XCTUnwrap(URL(string: "https://example.com:8443/reports/42"))
        let scheme = try XCTUnwrap(URL(string: "http://example.com/reports/42"))
        XCTAssertNil(DrelTrustedAppLinkOpener.trustedAppClaiming(url: subdomain, registry: registry))
        XCTAssertNil(DrelTrustedAppLinkOpener.trustedAppClaiming(url: port, registry: registry))
        XCTAssertNil(DrelTrustedAppLinkOpener.trustedAppClaiming(url: scheme, registry: registry))
    }

    func testDoesNotClaimWhenRouteIsOutsideTheManifestAllowlist() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/not-allowed"))
        XCTAssertNil(DrelTrustedAppLinkOpener.trustedAppClaiming(url: url, registry: makeRegistry()))
    }

    func testFallbackPrefersTrustedAppOverBrowserForRegisteredOrigin() throws {
        let payload = PushPayload(userInfo: [
            "appId": appID,
            "url": "https://example.com/reports/42?tab=summary",
            "title": "Example"
        ])
        let decision = DrelAppOpenFallback.decide(
            appID: appID,
            route: "/reports/42",
            untrustedManifests: [],
            payload: payload,
            registry: makeRegistry()
        )
        guard case .openTrustedApp(let claim) = decision else {
            return XCTFail("expected a trusted app fallback")
        }
        XCTAssertEqual(claim.manifest.appID, appID)
        XCTAssertEqual(claim.route, "/reports/42")
        XCTAssertEqual(claim.parameters["tab"], "summary")
    }

    func testFallbackClaimsRegisteredAppWhenPayloadHasNoURL() throws {
        let payload = PushPayload(userInfo: [
            "appId": appID,
            "route": "/reports/42",
            "title": "Example"
        ])
        let decision = DrelAppOpenFallback.decide(
            appID: appID,
            route: "/reports/42",
            untrustedManifests: [],
            payload: payload,
            registry: makeRegistry()
        )
        guard case .openTrustedApp(let claim) = decision else {
            return XCTFail("expected a trusted app fallback")
        }
        XCTAssertEqual(claim.manifest.appID, appID)
        XCTAssertEqual(claim.route, "/reports/42")
    }

    func testFallbackKeepsRouteAndStringParametersForRegisteredApp() {
        let payload = PushPayload(userInfo: [
            "appId": appID,
            "route": "/reports/42",
            "params": ["tab": "summary", "verbose": 1, "ignored": ["nested"]],
            "title": "Example"
        ])
        let decision = DrelAppOpenFallback.decide(
            appID: appID,
            route: "/reports/42",
            untrustedManifests: [],
            payload: payload,
            registry: makeRegistry()
        )
        guard case .openTrustedApp(let claim) = decision else {
            return XCTFail("expected a trusted app fallback")
        }
        XCTAssertEqual(claim.manifest.appID, appID)
        XCTAssertEqual(claim.route, "/reports/42", "the pushed route must not be replaced by the start URL")
        XCTAssertEqual(claim.parameters["tab"], "summary")
        XCTAssertEqual(claim.parameters["verbose"], "1")
        XCTAssertNil(claim.parameters["ignored"], "non-string parameters are not forwarded")
    }

    func testFallbackFallsBackToTheStartURLWhenRouteIsOutsideTheAllowlist() {
        let payload = PushPayload(userInfo: [
            "appId": appID,
            "route": "/not-allowed",
            "params": ["tab": "summary"],
            "title": "Example"
        ])
        let decision = DrelAppOpenFallback.decide(
            appID: appID,
            route: "/not-allowed",
            untrustedManifests: [],
            payload: payload,
            registry: makeRegistry()
        )
        guard case .openTrustedApp(let claim) = decision else {
            return XCTFail("expected the registered app's start URL fallback")
        }
        XCTAssertEqual(claim.manifest.appID, appID)
        XCTAssertEqual(claim.route, "/index.html", "a disallowed route must not reach the app")
        XCTAssertEqual(claim.parameters, [:])
    }
}
