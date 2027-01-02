import XCTest

/// The channel menu on the home screen carries "扫码添加服务器", and pairing
/// by that entry switches the card to the new server without a second trip
/// through the channel list. The simulator has no camera, so the entry falls
/// back to the paste alert there — the same fallback the settings page has
/// always had when the camera permission is refused.
///
/// Screenshots land in `/tmp/drel-scan-server-*.png` on the host that runs
/// the simulator.
final class HomeScanServerTests: XCTestCase {
    private let fixtureServer = "http://127.0.0.1:18081"

    func testChannelMenuEntryPairsWithTheFixtureServerAndSwitchesToIt() {
        let app = launch()
        let picker = app.buttons["home.push.channel-picker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 15))
        XCTAssertTrue(picker.label.contains("官方 Drel"), picker.label)
        shot(app, "home-before")

        picker.tap()
        // On main this is the record of a menu that lists channels only, so
        // the screenshot comes before the assertion; the wait gives the menu
        // time to settle.
        let scan = app.buttons["home.push.scan-server"]
        _ = scan.waitForExistence(timeout: 3)
        shot(app, "channel-menu")
        XCTAssertTrue(scan.exists, "the channel menu must offer the scan entry")

        scan.tap()
        let alert = app.alerts["连接推送服务"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "without a camera the entry asks for the code instead")
        let field = alert.textFields.firstMatch
        XCTAssertTrue(field.exists)
        field.tap()
        // The alert pre-fills the pasteboard for ordinary users; clear it so
        // this test imports exactly the fixture server.
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 256))
        field.typeText(fixtureServer)
        // What the alert will read when "连接" is tapped; a pre-fill longer
        // than the deletes would leave its tail in front of the address.
        let typed = field.value as? String ?? ""
        XCTAssertTrue(typed.hasSuffix(fixtureServer), "the field should end with the fixture server, got: \(typed)")
        alert.buttons["连接"].tap()

        let address = app.descendants(matching: .any).matching(identifier: "home.push.address").firstMatch
        XCTAssertTrue(
            waitUntil(timeout: 20) { address.label.contains(self.fixtureServer) },
            "the card must show the paired server's address by itself, got: \(address.label); the field read: \(typed)"
        )
        XCTAssertTrue(
            waitUntil(timeout: 5) { picker.label.contains("Simulator Self-hosted") },
            "the menu label must name the paired server, got: \(picker.label)"
        )
        shot(app, "home-switched")
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--UITesting", "-UITesting", "--reset-self-hosted-push",
            "-AppleLanguages", "(zh-Hans)",
            "-AppleLocale", "zh_CN"
        ]
        app.launchEnvironment = [
            "AppleLanguages": "(zh-Hans)",
            "AppleLocale": "zh_CN",
            "WBK_OFFICIAL_PUSH_TEST_STATE": "initial-ready",
            "WBK_OFFICIAL_PUSH_TEST_IDENTITY": "official_test_identity_0123456789abcdef",
            "WBK_SELF_HOSTED_UI_TEST_DEVICE_TOKEN": "simulator-ui-validation-token",
            "WBK_SELF_HOSTED_UI_TEST_FIXTURE": "1"
        ]
        app.launch()
        return app
    }

    private func waitUntil(timeout: TimeInterval, condition: @escaping () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return condition()
    }

    /// Taken once the caller's condition has been met; no time of its own.
    private func shot(_ app: XCUIApplication, _ name: String) {
        let screenshot = app.screenshot()
        let path = "/tmp/drel-scan-server-\(name).png"
        try? screenshot.image.pngData()?.write(to: URL(fileURLWithPath: path))
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = URL(fileURLWithPath: path).lastPathComponent
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
