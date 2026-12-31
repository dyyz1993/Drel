import XCTest
import WebBridgeKit
@testable import Drel

final class PrivatePushImportTests: XCTestCase {
    private let origin = "https://private.example.com"

    private func descriptor(_ fields: [String: Any]) throws -> SelfHostedPushDescriptor {
        let defaults = [
            "schema": "drel.self-hosted-push.v1", "name": "Drel Private",
            "publicBaseURL": origin, "registrationPath": "/self-hosted/register",
            "pairingPath": "/self-hosted/pairings", "healthPath": "/health"
        ] as [String: Any]
        let data = try JSONSerialization.data(withJSONObject: defaults.merging(fields) { _, new in new })
        return try JSONDecoder().decode(SelfHostedPushDescriptor.self, from: data)
    }

    func testPrivatePathsAndLegacyDescriptor() throws {
        let imported = try SelfHostedPushConfiguration.parseImport(
            "drel://self-hosted-push?server=https%3A%2F%2Fprivate.example.com&token=single-use"
        )
        XCTAssertEqual(imported.pairingToken, "single-use")
        let api = try descriptor([
            "pullPath": "/api/v1/events/pull", "waitPath": "/api/v1/events/wait",
            "requiresPairingToken": true
        ])
        try api.validate(for: imported)
        XCTAssertEqual(api.pullPath, "/api/v1/events/pull")
        XCTAssertEqual(api.waitPath, "/api/v1/events/wait")
        XCTAssertEqual(api.requiresPairingToken, true)
        let legacy = try descriptor([:])
        try legacy.validate(for: imported)
        XCTAssertNil(legacy.waitPath)
        XCTAssertNil(legacy.requiresPairingToken)
    }

    func testDescriptorCannotRedirectPrivateAPIToAnotherHost() throws {
        let imported = try SelfHostedPushConfiguration.parseImport(origin)
        for field in ["pullPath", "waitPath", "registrationPath", "publicBaseURL"] {
            let api = try descriptor([field: "https://other.example.com/path"])
            XCTAssertThrowsError(try api.validate(for: imported))
        }
        let api = try descriptor(["waitPath": "//other.example.com/wait"])
        XCTAssertThrowsError(try api.validate(for: imported))
    }

    func testSingleScanPinsThePrivateCatalogToTheSameServerAndPublicKey() throws {
        let key = String(repeating: "A", count: 43)
        let reader = String(repeating: "B", count: 43)
        let gatewayID = "private-" + String(key.prefix(16))
        let parsed = try SelfHostedPushConfiguration.parseImport(
            "drel://self-hosted-push?server=https%3A%2F%2Fprivate.example.com&token=\(reader)&gatewayKey=\(key)"
        )
        let api = try descriptor(["requiresPairingToken": true, "gatewayPath": "/api/v1/gateway"])
        func gateway(_ url: String, _ path: String, _ anchor: String) -> HTMLAppGatewayConfiguration {
            HTMLAppGatewayConfiguration(
                id: gatewayID, name: "Private", baseURL: url, healthPath: "/health",
                manifestPath: path, publicKeyID: gatewayID, publicKey: anchor
            )
        }
        let path = "/api/v1/html-apps?reader=\(reader)"
        try api.validateGateway(gateway(origin, path, key), for: parsed)
        XCTAssertThrowsError(try api.validateGateway(gateway("https://other.example.com", path, key), for: parsed))
        XCTAssertThrowsError(try api.validateGateway(gateway(origin, path, reader), for: parsed))
        XCTAssertThrowsError(try api.validateGateway(gateway(origin, path + "&extra=1", key), for: parsed))
        XCTAssertThrowsError(try api.validateGateway(gateway(origin, "//other.example.com", key), for: parsed))
        XCTAssertThrowsError(try descriptor([:]).validate(for: parsed))
        XCTAssertThrowsError(try api.validate(for: SelfHostedPushConfiguration.parseImport(origin)))
    }
}
