import XCTest
@testable import Drel
import WebBridgeKit

@MainActor
final class DrelOAuthLaunchIntegrationTests: XCTestCase {
    func testPrepareLaunchReturnsImmediatelyWhenAuthorizationIsMissing() {
        let manifest = HTMLAppManifest(
            appID: "app.issue-51.unregistered",
            name: "Issue 51",
            startURL: "https://issue-51.invalid/",
            allowedOrigins: ["https://issue-51.invalid"],
            capabilities: [],
            routes: ["/"],
            cache: HTMLAppCachePolicy(strategy: .networkOnly, version: "issue-51", persistent: false)
        )
        let target = HTMLAppLaunchTarget(
            manifest: manifest,
            pageURL: URL(string: "https://issue-51.invalid/")!,
            resourceManifestURL: nil,
            offlineMode: .networkOnly,
            context: HTMLAppLaunchContext(
                appID: manifest.appID,
                route: "/",
                parameters: [:],
                source: .direct
            )
        )

        let started = Date()
        let context = DrelOAuthLaunchIntegration.prepareLaunch(
            target,
            gatewayIdentity: "issue-51"
        )
        let elapsed = Date().timeIntervalSince(started)

        XCTAssertNil(context)
        XCTAssertLessThan(elapsed, 2.0, "prepareLaunch must not block the main actor while gateway manifests sync")
    }
}
