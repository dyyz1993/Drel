import CryptoKit
import XCTest
@testable import Drel
import WebBridgeKit

final class DrelOAuthBrokerTests: XCTestCase {
    private let appID = "app.example.invalid"
    private let origin = "https://api.example.invalid:8443"
    private let gatewayKey = "test-gateway-key"
    private let storageKey = "com.webbridgekit.superapp.oauth.manifest-authorizations"

    private func manifest() -> DrelOAuthManifestAuthorization {
        .init(
            schemaVersion: "1",
            provider: "drel-device-grant-v1",
            clientId: appID,
            resource: .init(baseURL: origin, pathPrefix: "/api/"),
            scopes: ["workspace.read", "bots.read"],
            refreshPolicy: .init(idleTimeoutSeconds: 100, absoluteLifetimeSeconds: 200, rotateOnRefresh: true)
        )
    }

    private func trustedManifest() -> HTMLAppManifest {
        HTMLAppManifest(
            appID: appID,
            name: "VOT",
            startURL: origin + "/",
            allowedOrigins: [origin],
            capabilities: [],
            routes: ["/"],
            cache: HTMLAppCachePolicy(strategy: .networkOnly, version: "oauth-test", persistent: false)
        )
    }

    private func grant(expiresIn: TimeInterval = 300, refreshToken: String = "refresh-1") -> DrelOAuthGrant {
        let now = Date()
        return .init(
            contextKey: "gateway|\(appID)|\(origin)|\(appID)|\(origin)",
            gatewayIdentity: "gateway",
            appID: appID,
            documentOrigin: origin,
            clientID: appID,
            resourceOrigin: origin,
            grantID: "grant",
            scope: try! DrelOAuthScope.set(["workspace.read", "bots.read"]),
            accessToken: "access",
            refreshToken: refreshToken,
            accessTokenExpiresAt: now.addingTimeInterval(expiresIn),
            refreshTokenExpiresAt: now.addingTimeInterval(1000),
            lastRefreshedAt: now
        )
    }

    private func makeBroker(
        consent: MockConsent = MockConsent(allowed: true),
        result: @escaping @Sendable (URLRequest) async throws -> (Data, Int)
    ) throws -> DrelOAuthBroker {
        let registry = HTMLAppTrustRegistry(storage: InMemoryStorage())
        let trusted = trustedManifest()
        try registry.register(trusted)

        let authorizationData = try JSONEncoder().encode(manifest())
        let snapshot = DrelOAuthAuthorizationSnapshot(
            appID: appID,
            authorization: authorizationData,
            manifestFingerprint: DrelOAuthGatewayAuthorizationIntegration.fingerprint(trusted)
        )
        let state = DrelOAuthAuthorizationSnapshotState(
            gateways: [gatewayKey: [appID: snapshot]]
        )
        let storage = InMemoryStorage(initial: [
            storageKey: try JSONEncoder().encode(state)
        ])

        return DrelOAuthBroker(
            trustRegistry: registry,
            storage: storage,
            authorizationGatewayKey: gatewayKey,
            keyStore: MockKeyStore(),
            tokenStore: InMemorySecureTokenStore(),
            httpClient: MockHTTPClient(result: result),
            consentPresenter: consent,
            now: { Date(timeIntervalSince1970: 1000) }
        )
    }

    func testInvalidRefreshOriginFailsBeforeDispatch() async throws {
        let client = MockHTTPClient { _ in
            XCTFail("An invalid origin must not reach the network")
            throw DrelOAuthError.networkUnavailable
        }
        let service = DrelOAuthService(keyStore: MockKeyStore(), httpClient: client)
        for origin in ["https://[", "", "http://example.org"] {
            do {
                _ = try await service.refresh(resourceBaseURL: origin, grantID: "grant", refreshToken: "refresh")
                XCTFail("Accepted invalid resource origin")
            } catch {
                XCTAssertEqual(error as? DrelOAuthError, .manifestInvalid(.invalidResourceOrigin))
            }
        }
    }

    func testUnpairedConsentGrantsManifestScopesAndIsReusedWithoutConsent() async throws {
        let consents = Counter()
        let grants = Counter()
        let broker = try makeBroker(consent: MockConsent(allowed: true, counter: consents)) { request in
            switch request.url?.path {
            case "/api/v1/auth/drel/grants":
                await grants.increment()
                let json = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any] ?? [:]
                XCTAssertNil(json["pairingRequestId"])
                XCTAssertEqual(json["displayName"] as? String, "VOT")
                XCTAssertEqual(json["returnRoute"] as? String, "/")
                XCTAssertEqual(Set(json["requestedScopes"] as? [String] ?? []), ["workspace.read", "bots.read"])
                XCTAssertNil(Self.jwtClaims(json["deviceGrant"] as? String ?? "")["pairingRequestId"])
                XCTAssertEqual(request.value(forHTTPHeaderField: "DPoP")?.isEmpty, false)
                return (Self.grantResponse(refreshToken: "refresh-unpaired"), 200)
            default:
                return (Data(#"{"version":"test"}"#.utf8), 200)
            }
        }
        try await broker.revoke(gatewayIdentity: "gateway", appID: appID, documentOrigin: origin)

        // Opening the app without any pairing parameter presents consent once and completes an
        // unpaired grant carrying the full signed-manifest scope set.
        let granted = try await broker.authorizationRequest(
            scopes: [], gatewayIdentity: "gateway", appID: appID, documentOrigin: origin, pairingRequestID: nil
        )
        XCTAssertEqual(granted.status, "granted")
        XCTAssertEqual(Set((granted.scope ?? "").split(separator: " ").map(String.init)), ["workspace.read", "bots.read"])
        let consentCount = await consents.value
        let grantCount = await grants.value
        XCTAssertEqual(consentCount, 1)
        XCTAssertEqual(grantCount, 1)

        // A protected request then rides the stored grant, and reopening reuses it: no second
        // consent and no second grant call.
        let first = try await broker.fetch(
            gatewayIdentity: "gateway", appID: appID, documentOrigin: origin,
            request: ["path": "/api/config", "method": "GET"]
        )
        XCTAssertEqual(first.status, 200)
        let second = try await broker.fetch(
            gatewayIdentity: "gateway", appID: appID, documentOrigin: origin,
            request: ["path": "/api/config", "method": "GET"]
        )
        XCTAssertEqual(second.status, 200)
        let consentCountAfter = await consents.value
        let grantCountAfter = await grants.value
        XCTAssertEqual(consentCountAfter, 1)
        XCTAssertEqual(grantCountAfter, 1)
        let status = try broker.status(gatewayIdentity: "gateway", appID: appID, documentOrigin: origin)
        XCTAssertEqual(status.status, "granted")
        XCTAssertEqual(Set((status.scope ?? "").split(separator: " ").map(String.init)), ["workspace.read", "bots.read"])
        try await broker.revoke(gatewayIdentity: "gateway", appID: appID, documentOrigin: origin)
    }

    func testConcurrentAuthorizationRequestsShareConsentAndGrant() async throws {
        let consents = Counter()
        let grants = Counter()
        let broker = try makeBroker(consent: MockConsent(allowed: true, counter: consents, delay: 0.3)) { request in
            if request.url?.path == "/api/v1/auth/drel/grants" {
                grants.increment()
                return (Self.grantResponse(refreshToken: "refresh-concurrent"), 200)
            }
            return (Data(), 404)
        }
        try await broker.revoke(gatewayIdentity: "gateway", appID: appID, documentOrigin: origin)
        async let first = broker.authorizationRequest(scopes: [], gatewayIdentity: "gateway", appID: appID, documentOrigin: origin, pairingRequestID: nil)
        async let second = broker.authorizationRequest(scopes: [], gatewayIdentity: "gateway", appID: appID, documentOrigin: origin, pairingRequestID: nil)
        async let third = broker.authorizationRequest(scopes: [], gatewayIdentity: "gateway", appID: appID, documentOrigin: origin, pairingRequestID: nil)
        let results = try await [first, second, third]
        XCTAssertEqual(results.map(\.status), ["granted", "granted", "granted"])
        XCTAssertEqual(consents.value, 1)
        XCTAssertEqual(grants.value, 1)
        try await broker.revoke(gatewayIdentity: "gateway", appID: appID, documentOrigin: origin)
    }

    func testSeparateInjectedBrokersDoNotShareAuthorizationResults() async throws {
        let deniedConsents = Counter()
        let allowedConsents = Counter()
        let grants = Counter()
        let denied = try makeBroker(consent: MockConsent(allowed: false, counter: deniedConsents, delay: 0.3)) { _ in
            XCTFail("A denied authorization must not issue a grant")
            return (Data(), 404)
        }
        let allowed = try makeBroker(consent: MockConsent(allowed: true, counter: allowedConsents, delay: 0.3)) { request in
            if request.url?.path == "/api/v1/auth/drel/grants" {
                grants.increment()
                return (Self.grantResponse(refreshToken: "isolated-broker-refresh"), 200)
            }
            return (Data(), 404)
        }
        let gateway = "isolated-broker-\(UUID().uuidString)"
        async let rejected = try? denied.authorizationRequest(scopes: [], gatewayIdentity: gateway, appID: appID, documentOrigin: origin, pairingRequestID: nil)
        async let accepted = try? allowed.authorizationRequest(scopes: [], gatewayIdentity: gateway, appID: appID, documentOrigin: origin, pairingRequestID: nil)
        let (rejectedResult, acceptedResult) = await (rejected, accepted)
        XCTAssertNil(rejectedResult)
        XCTAssertEqual(acceptedResult?.status, "granted")
        XCTAssertEqual(deniedConsents.value, 1)
        XCTAssertEqual(allowedConsents.value, 1)
        XCTAssertEqual(grants.value, 1)
        try await allowed.revoke(gatewayIdentity: gateway, appID: appID, documentOrigin: origin)
    }

    func testDecliningUnpairedConsentStopsWithoutAGrant() async throws {
        let grants = Counter()
        let broker = try makeBroker(consent: MockConsent(allowed: false)) { request in
            if request.url?.path == "/api/v1/auth/drel/grants" { await grants.increment() }
            return (Data(), 404)
        }
        try await broker.revoke(gatewayIdentity: "gateway", appID: appID, documentOrigin: origin)
        do {
            _ = try await broker.authorizationRequest(
                scopes: [], gatewayIdentity: "gateway", appID: appID, documentOrigin: origin, pairingRequestID: nil
            )
            XCTFail("Declining consent must not create a grant")
        } catch let error as DrelOAuthError {
            XCTAssertEqual(error, .userCancelled)
        }
        let grantCount = await grants.value
        XCTAssertEqual(grantCount, 0)
    }

    private static func jwtClaims(_ token: String) -> [String: Any] {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return [:] }
        var base64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64.append("=") }
        guard let payload = Data(base64Encoded: base64) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any] ?? [:]
    }

    func testScopeRequestCannotExceedSignedManifest() async throws {
        let broker = try makeBroker { _ in (Data(), 200) }
        do {
            _ = try await broker.authorizationRequest(
                scopes: ["workspace.read", "admin"],
                gatewayIdentity: "gateway",
                appID: appID,
                documentOrigin: origin,
                pairingRequestID: nil
            )
            XCTFail("Scope outside the signed manifest must fail closed")
        } catch let error as DrelOAuthError {
            XCTAssertEqual(error, .scopeExceeded)
        }
    }

    func testConcurrentRefreshSharesOneFlightAndRotatesToken() async throws {
        let counter = Counter()
        let response = Self.grantResponse(refreshToken: "refresh-2")
        let broker = try makeBroker { request in
            guard request.url?.path == "/api/v1/auth/drel/refresh" else {
                return (Data(), 404)
            }
            await counter.increment()
            try? await Task.sleep(nanoseconds: 50_000_000)
            return (response, 200)
        }
        let stale = grant(expiresIn: -10)

        async let first = broker.refresh(grant: stale)
        async let second = broker.refresh(grant: stale)
        let results = try await [first, second]

        XCTAssertEqual(Set(results.map(\.refreshToken)), ["refresh-2"])
        let refreshCount = await counter.value
        XCTAssertEqual(refreshCount, 1)
        // The rotated refresh token must also land in the Keychain metadata, otherwise the
        // next loadGrant() sees metadata.refreshToken != token store and re-prompts for consent.
        let status = try broker.status(gatewayIdentity: "gateway", appID: appID, documentOrigin: origin)
        XCTAssertEqual(status.status, "granted", "A refreshed grant must still load as granted")
        try DrelOAuthKeychainStore().delete(account: stale.contextKey)
    }

    func testRevocationClearsRefreshTokenAndGrantMetadata() async throws {
        let broker = try makeBroker { request in
            request.url?.path == "/api/v1/auth/drel/revoke" ? (Data(), 204) : (Data(), 404)
        }
        let grant = grant()
        try broker.storeGrantForTesting(grant)

        try await broker.revoke(
            gatewayIdentity: "gateway",
            appID: appID,
            documentOrigin: origin
        )

        let status = try broker.status(
            gatewayIdentity: "gateway",
            appID: appID,
            documentOrigin: origin
        )
        XCTAssertEqual(status.status, "consent_required")
        XCTAssertNil(try DrelOAuthKeychainGrantMetadataStore().load(contextKey: grant.contextKey))
    }

    func testRefreshRejectedByServerDropsTheDeadGrantAndAsksForAuthorization() async throws {
        let broker = try makeBroker { request in
            request.url?.path == "/api/v1/auth/drel/refresh"
                ? (Data(#"{"error":"invalid_grant"}"#.utf8), 400)
                : (Data(), 404)
        }
        let grant = grant(expiresIn: -10)
        try broker.storeGrantForTesting(grant)

        do {
            _ = try await broker.refresh(grant: grant)
            XCTFail("A refresh the server rejected must not hand back a grant")
        } catch let error as DrelOAuthError {
            XCTAssertEqual(error, .authorizationRequired)
        }

        // The local copy still looks valid for months; it must be gone so the bridge
        // re-authorizes instead of retrying the dead token on every poll.
        let status = try broker.status(gatewayIdentity: "gateway", appID: appID, documentOrigin: origin)
        XCTAssertEqual(status.status, "consent_required")
        XCTAssertNil(try DrelOAuthKeychainGrantMetadataStore().load(contextKey: grant.contextKey))
    }

    func testRefreshTransportFailureKeepsTheGrantForRetry() async throws {
        let broker = try makeBroker { request in
            request.url?.path == "/api/v1/auth/drel/refresh" ? (Data(), 503) : (Data(), 404)
        }
        let grant = grant(expiresIn: -10)
        try broker.storeGrantForTesting(grant)

        do {
            _ = try await broker.refresh(grant: grant)
            XCTFail("An unreachable refresh endpoint must fail the call")
        } catch let error as DrelOAuthError {
            XCTAssertEqual(error, .networkUnavailable)
        }

        let status = try broker.status(gatewayIdentity: "gateway", appID: appID, documentOrigin: origin)
        XCTAssertEqual(status.status, "granted", "A transport failure says nothing about the grant")
        try DrelOAuthKeychainStore().delete(account: grant.contextKey)
    }

    private static func grantResponse(refreshToken: String) -> Data {
        let object: [String: Any] = [
            "grantId": "rotated-grant",
            "scope": "bots.read workspace.read",
            "accessToken": "rotated-access",
            "tokenType": "DPoP",
            "expiresIn": 300,
            "refreshToken": refreshToken,
            "refreshExpiresIn": 1000
        ]
        return try! JSONSerialization.data(withJSONObject: object)
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int {
            lock.lock()
            defer { lock.unlock() }
            return count
        }
        func increment() {
            lock.lock()
            defer { lock.unlock() }
            count += 1
        }
    }

    private final class InMemoryStorage: HTMLAppRuntimeStorage {
        private var values: [String: Data]
        init(initial: [String: Data] = [:]) { values = initial }
        func data(forKey key: String) -> Data? { values[key] }
        func set(_ data: Data?, forKey key: String) { values[key] = data }
    }

    private struct MockHTTPClient: DrelOAuthHTTPClient {
        let result: @Sendable (URLRequest) async throws -> (Data, Int)

        func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let (data, status) = try await result(request)
            return (
                data,
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: status,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!
            )
        }
    }

    private struct MockKeyStore: DrelOAuthDeviceKeyStoring {
        private let key = P256.Signing.PrivateKey()

        func currentIdentity() throws -> DrelOAuthDeviceIdentity? {
            .init(deviceID: "device", usesSecureEnclave: false)
        }

        func generateIdentity() throws -> DrelOAuthDeviceIdentity {
            .init(deviceID: "device", usesSecureEnclave: false)
        }

        func sign(payload: Data) throws -> P256.Signing.ECDSASignature {
            try key.signature(for: payload)
        }

        func publicKeyJWK() throws -> [String: String] {
            ["kty": "EC", "crv": "P-256", "x": "x", "y": "y"]
        }

        func deleteIdentity() throws {}
    }

    private final class InMemorySecureTokenStore: DrelOAuthTokenStoring {
        private var tokens: [String: String] = [:]

        func saveRefreshToken(_ token: String, account: String) throws {
            tokens[account] = token
        }

        func loadRefreshToken(account: String) throws -> String? {
            tokens[account]
        }

        func delete(account: String) throws {
            tokens.removeValue(forKey: account)
        }

        func removeAll() throws {
            tokens.removeAll()
        }
    }

    private final class MockConsent: DrelOAuthConsentPresenting {
        let allowed: Bool
        let counter: Counter?
        let delay: TimeInterval

        init(allowed: Bool, counter: Counter? = nil, delay: TimeInterval = 0) {
            self.allowed = allowed
            self.counter = counter
            self.delay = delay
        }

        @MainActor
        func request(
            appName _: String,
            resourceOrigin _: String,
            scopes _: [String],
            completion: @escaping (Bool) -> Void
        ) {
            counter?.increment()
            if delay > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [allowed] in completion(allowed) }
            } else {
                completion(allowed)
            }
        }
    }
}
