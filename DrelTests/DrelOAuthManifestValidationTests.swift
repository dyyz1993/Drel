import XCTest
@testable import Drel

final class DrelOAuthManifestValidationTests: XCTestCase {
    private struct RawManifest: Codable {
        let appId: String
        let startURL: String
        let allowedOrigins: [String]
        let authorization: DrelOAuthManifestAuthorization
    }

    private func manifest(
        clientID: String = "app.example.invalid",
        baseURL: String = "https://api.example.invalid:8443",
        prefix: String = "/api/",
        scopes: [String] = ["workspace.read", "bots.read"]
    ) -> DrelOAuthManifestAuthorization {
        .init(
            schemaVersion: "1",
            provider: "drel-device-grant-v1",
            clientId: clientID,
            resource: .init(baseURL: baseURL, pathPrefix: prefix),
            scopes: scopes,
            refreshPolicy: .init(idleTimeoutSeconds: 100, absoluteLifetimeSeconds: 200, rotateOnRefresh: true)
        )
    }

    func testAcceptsExactContractManifest() throws {
        let result = try DrelOAuthManifestValidator.validate(
            authorization: manifest(),
            startURL: "https://api.example.invalid:8443/",
            allowedOrigins: ["https://api.example.invalid:8443"],
            trustedAppID: "app.example.invalid"
        )
        XCTAssertEqual(result.resourceOrigin, "https://api.example.invalid:8443")
        XCTAssertEqual(result.scopes.count, 2)
    }

    func testRejectsWrongAppClientProviderForbiddenScopeAndPrefix() {
        let origins = ["https://api.example.invalid:8443"]
        let appID = "app.example.invalid"
        let startURL = "https://api.example.invalid:8443/"
        XCTAssertThrowsError(try DrelOAuthManifestValidator.validate(authorization: manifest(), startURL: startURL, allowedOrigins: origins, trustedAppID: "other.app"))
        XCTAssertThrowsError(try DrelOAuthManifestValidator.validate(authorization: manifest(clientID: "other"), startURL: startURL, allowedOrigins: origins, trustedAppID: appID))
        XCTAssertThrowsError(try DrelOAuthManifestValidator.validate(authorization: manifest(prefix: "/api"), startURL: startURL, allowedOrigins: origins, trustedAppID: appID))
        XCTAssertThrowsError(try DrelOAuthManifestValidator.validate(authorization: manifest(scopes: ["admin"]), startURL: startURL, allowedOrigins: origins, trustedAppID: appID))
        XCTAssertThrowsError(try DrelOAuthManifestValidator.validate(authorization: manifest(), startURL: startURL, allowedOrigins: ["https://other.example"], trustedAppID: appID))
        XCTAssertThrowsError(try DrelOAuthManifestValidator.validate(authorization: manifest(), startURL: startURL, allowedOrigins: [], trustedAppID: appID))
    }

    private func validatedManifest() throws -> DrelOAuthValidatedManifest {
        try DrelOAuthManifestValidator.validate(
            authorization: manifest(),
            startURL: "https://api.example.invalid:8443/",
            allowedOrigins: ["https://api.example.invalid:8443"],
            trustedAppID: "app.example.invalid"
        )
    }

    func testFetchPathEnforcement() throws {
        let result = try validatedManifest()
        let refused = [
            "/config", "/api", "/api//x", "/api/../config", "/api/%2e%2e/x", "/api/a%2F%2Fb",
            "/api/a%5Cb", "/api\\x", "//evil", "/api/x#y", "/api/x?a=b#c", "/api/x\ny",
            "/api/x?", "/api/x?a=%ZZ", "/api/x?%", "/api/x?a=\0"
        ]
        for path in refused {
            XCTAssertFalse(DrelOAuthManifestValidator.isAuthorizedPath(path, manifest: result), path)
        }
    }

    func testFetchPathAllowsAQueryThatCarriesNoCredential() throws {
        let result = try validatedManifest()
        let authorized = [
            "/api/config", "/api/", "/api/a%20b/c", "/api/%C3%A9",
            "/api/x?page=2", "/api/bots/x/files?path=a%20b.txt&w=1",
            "/api/jobs/y/events?since=1700000000&order=desc", "/api/x?pageToken=abc&size=10",
            "/api/x?next_token=abc", "/api/x?nextPageToken=abc", "/api/x?token=",
            "/api/x?q=a..b", "/api/x?returnTo=/api/a%2F%2Fb", "/api/x?mode=x%23y",
            "/api/x?a=1&b=2&a=3", "/api/x?tags=a&tags=b", "/api/x?query=access_token"
        ]
        for path in authorized {
            XCTAssertTrue(DrelOAuthManifestValidator.isAuthorizedPath(path, manifest: result), path)
        }
    }

    func testFetchPathRefusesACredentialInTheQuery() throws {
        let result = try validatedManifest()
        let refused = [
            "/api/x?t=1", "/api/x?T=1", "/api/x?a=1&t=2", "/api/x?token=1", "/api/x?access_token=1",
            "/api/x?ACCESS_TOKEN=1", "/api/x?refresh_token=1", "/api/x?id_token=1", "/api/x?api_token=abc",
            "/api/x?authToken=abc", "/api/x?sessionToken=abc", "/api/x?access%5Ftoken=1",
            "/api/x?access%255Ftoken=1", "/api/x?to%6Ben=1", "/api/x?client_secret=1",
            "/api/x?clientSecret=abc", "/api/x?apikey=abc", "/api/x?api_key=abc", "/api/x?api-key=abc",
            "/api/x?password=x", "/api/x?assertion=x", "/api/x?device_key=x"
        ]
        for path in refused {
            XCTAssertFalse(DrelOAuthManifestValidator.isAuthorizedPath(path, manifest: result), path)
        }
    }

    func testRawManifestRequiresTrustedAppIDAndAuthorization() throws {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let raw = try encoder.encode(
            RawManifest(
                appId: "app.example.invalid",
                startURL: "https://api.example.invalid:8443/",
                allowedOrigins: ["https://api.example.invalid:8443"],
                authorization: manifest()
            )
        )
        XCTAssertThrowsError(try DrelOAuthManifestValidator.validate(
            rawManifestData: raw,
            allowedOrigins: ["https://api.example.invalid:8443"],
            trustedAppID: "other"
        ))
        let noAuth = try JSONEncoder().encode(["appId": "app.example.invalid"])
        XCTAssertThrowsError(try DrelOAuthManifestValidator.validate(
            rawManifestData: noAuth,
            allowedOrigins: ["https://api.example.invalid:8443"],
            trustedAppID: "app.example.invalid"
        ))
    }
}
