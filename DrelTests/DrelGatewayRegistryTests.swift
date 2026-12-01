import XCTest
@testable import Drel
import WebBridgeKit

/// Regression for the real-device defect where a freshly activated self-hosted gateway
/// ("VOT shanbox") vanished as soon as the app center re-saved its stale active gateway.
final class DrelGatewayRegistryTests: XCTestCase {
    private final class MemoryStorage: HTMLAppRuntimeStorage {
        private var values: [String: Data] = [:]
        func data(forKey key: String) -> Data? { values[key] }
        func set(_ data: Data?, forKey key: String) { values[key] = data }
    }

    func testStaleRegistryInstanceCannotClobberGatewaySavedByAnotherInstance() throws {
        let storage = MemoryStorage()
        // Long-lived instance created at app launch, before any custom gateway exists.
        let launchTime = HTMLAppGatewayRegistry(storage: storage)
        let official = HTMLAppGatewayConfiguration(id: "official", name: "Official", baseURL: "https://official.example.com")
        try launchTime.save(official, activate: true)

        // The gateway screen the user opens later imports and activates a self-hosted gateway.
        let gatewayScreen = HTMLAppGatewayRegistry(storage: storage)
        let shanbox = HTMLAppGatewayConfiguration(id: "shanbox", name: "Shanbox", baseURL: "https://shanbox.example.com")
        try gatewayScreen.save(shanbox, activate: true)
        XCTAssertEqual(gatewayScreen.activeGateway(), shanbox)

        // The app center's reload re-saves the active gateway from the launch-time instance.
        XCTAssertEqual(launchTime.activeGateway(), shanbox, "A stale snapshot must not hide a gateway saved by another instance")
        try launchTime.activate(id: official.id)
        XCTAssertEqual(launchTime.allGateways().map(\.id), ["official", "shanbox"], "Re-saving from a stale snapshot must not drop another instance's gateway")
        XCTAssertEqual(HTMLAppGatewayRegistry(storage: storage).activeGateway(), official)
        XCTAssertEqual(HTMLAppGatewayRegistry(storage: storage).allGateways().count, 2)
    }
}
