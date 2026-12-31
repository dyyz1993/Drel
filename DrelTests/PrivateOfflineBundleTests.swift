import Foundation
import WebBridgeKit
import XCTest

final class PrivateOfflineBundleTests: XCTestCase {
    // Captured from a local Worker with DREL_TEST_FIXTURE=/tmp/release.json
    // node tools/test-private-relay.mjs. The private signing key is never exported.
    private struct Release: Decodable, HTMLAppPackageTransport {
        let publicKey: String
        let publicKeyID: String
        let manifest: HTMLAppManifest
        let resources: [String: String]

        func data(from url: URL, maximumBytes: Int) async throws -> HTMLAppPackageTransportResponse {
            let data = Data(try XCTUnwrap(resources[url.absoluteString]).utf8)
            XCTAssertLessThanOrEqual(data.count, maximumBytes)
            return HTMLAppPackageTransportResponse(data: data, finalURL: url)
        }
    }

    func testWorkerReleaseVerifiesAndInstallsWithThePhoneSDK() async throws {
        let release = try JSONDecoder().decode(Release.self, from: Data(Self.fixture.utf8))
        let verify = try XCTUnwrap(HTMLAppGatewayOnboardingService.offlineFallbackSignatureVerifier(
            publicKeyID: release.publicKeyID, publicKey: release.publicKey
        ))
        let manifest = release.manifest
        XCTAssertTrue(verify(manifest))
        XCTAssertTrue(manifest.validate(requiringSignature: true).isValid)
        XCTAssertTrue(manifest.allows(route: try XCTUnwrap(URL(string: manifest.startURL)).path))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let installer = HTMLAppOfflinePackageInstaller(transport: release, packagesRoot: root)
        let installed = try await installer.install(appManifest: manifest)
        let locator = HTMLAppOfflinePackageLocator(packagesRoot: root)
        let index = try locator.entrypointURL(for: installed)
        XCTAssertTrue(try String(contentsOf: index, encoding: .utf8).contains("notes.js"))
        let script = index.deletingLastPathComponent().appendingPathComponent("notes.js")
        XCTAssertTrue(try String(contentsOf: script, encoding: .utf8).contains("离线就绪"))
        XCTAssertNotNil(locator.verifiedStaleOfflinePackage(appID: manifest.appID, signatureVerifier: verify))
        try Data("tampered".utf8).write(to: script)
        XCTAssertNil(locator.verifiedStaleOfflinePackage(appID: manifest.appID, signatureVerifier: verify))
    }

    private static let fixture = #"""
    {
      "publicKey": "xlb_YU4XMul9eDHZ7jh9vDInIhmEpVBVY9e8fBlFrqs",
      "publicKeyID": "private-xlb_YU4XMul9eDHZ",
      "manifest": {
        "schemaVersion": "1",
        "appId": "private.ced9da36158846c385d9.notes",
        "name": "离线笔记",
        "startURL": "https://private.example.com/bundles/bde54603-bc9b-4424-aa9b-f5b568d43713/files/index.html",
        "allowedOrigins": [
          "https://private.example.com"
        ],
        "capabilities": [],
        "capabilities_v2": [],
        "routes": [
          "/bundles/bde54603-bc9b-4424-aa9b-f5b568d43713/files/index.html"
        ],
        "cache": {
          "strategy": "manifest",
          "version": "1",
          "persistent": true,
          "restoresLastState": true,
          "resourceManifestURL": "https://private.example.com/bundles/bde54603-bc9b-4424-aa9b-f5b568d43713/package.json",
          "resourceManifestSHA256": "935296b6346bcd43dc001fe396598c18f5d491142da54367a45626885ddb8e41"
        },
        "signature": {
          "algorithm": "ed25519",
          "keyId": "private-xlb_YU4XMul9eDHZ",
          "value": "OQxPx1SiDMdCh5pHjXu8vt7JGTF1KSfyIto1-nBP25QvXnClVAEJeBLYZvGKwpqmPgDBTVBu1NHp4HY7Aha2Ag"
        }
      },
      "resources": {
        "https://private.example.com/bundles/bde54603-bc9b-4424-aa9b-f5b568d43713/package.json": "{\"schemaVersion\":\"1\",\"appId\":\"private.ced9da36158846c385d9.notes\",\"version\":\"1\",\"entrypoint\":\"index.html\",\"files\":[{\"path\":\"index.html\",\"size\":60,\"mimeType\":\"text/html\",\"sha256\":\"b19b9730afbd267e1fd5a2b528d23ce232f86342dab1e6d348b3c20c523ddd58\",\"url\":\"https://private.example.com/bundles/bde54603-bc9b-4424-aa9b-f5b568d43713/files/index.html\"},{\"path\":\"notes.js\",\"size\":43,\"mimeType\":\"text/javascript\",\"sha256\":\"b94945d5334a6547135be5d3f4f346295d910d59cd39ef39931335f8028bf187\",\"url\":\"https://private.example.com/bundles/bde54603-bc9b-4424-aa9b-f5b568d43713/files/notes.js\"}]}",
        "https://private.example.com/bundles/bde54603-bc9b-4424-aa9b-f5b568d43713/files/index.html": "<!doctype html><body><script src=\"notes.js\"></script></body>",
        "https://private.example.com/bundles/bde54603-bc9b-4424-aa9b-f5b568d43713/files/notes.js": "document.body.textContent = \"离线就绪\";"
      }
    }
    """#
}
