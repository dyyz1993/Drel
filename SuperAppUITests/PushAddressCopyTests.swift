import XCTest

/// "复制" copies the push address and nothing else. The usage sheet has its
/// own entries (the "…" menu on the card, a button on the channel page) and
/// carries the address with a copy of its own.
///
/// The tests read the pasteboard's change count only: reading its string from
/// the test runner raises the system's paste prompt and blocks. What landed
/// on the pasteboard is checked by the host that runs the simulator, which
/// samples `xcrun simctl pbpaste` while these run.
///
/// The confirmation HUD is recorded in screenshots, not asserted — see
/// `copy`. Screenshots land in `/tmp/drel-push-copy-*.png` on that host; they
/// are the before/after record of the change.
final class PushAddressCopyTests: XCTestCase {
    private let fixtureIdentity = "official_test_identity_0123456789abcdef"

    // MARK: - Home card

    func testCopyButtonCopiesTheAddressAndOpensNothing() {
        let app = launch()
        let expected = shownAddress(in: app)
        XCTAssertTrue(expected.contains(fixtureIdentity), expected)
        shot(app, "home-ready")

        copy(app, app.buttons["home.push.copy"], confirms: "推送地址已复制", shot: "home-copy-confirmed")
        // Until 2027-01-02 the usage sheet slid over that confirmation, which
        // read as "copy did not copy the address".
        XCTAssertFalse(app.buttons["pushExample.copy"].waitForExistence(timeout: 2), "the usage sheet must not open on copy")
        XCTAssertFalse(app.staticTexts["使用示例"].exists)
        shot(app, "home-after-copy")
    }

    func testTappingTheAddressCopiesIt() {
        let app = launch()
        let address = app.descendants(matching: .any).matching(identifier: "home.push.address").firstMatch
        _ = shownAddress(in: app)

        copy(app, address, confirms: "推送地址已复制")
        XCTAssertFalse(app.buttons["pushExample.copy"].waitForExistence(timeout: 2))
    }

    func testManageMenuCopiesPlainAndKeepsTheUsageSheetBehindItsOwnEntry() {
        let app = launch()
        _ = shownAddress(in: app)
        let menu = app.sheets.firstMatch

        app.buttons["home.push.manage"].tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        XCTAssertTrue(menu.buttons["复制完整地址"].exists)
        XCTAssertTrue(menu.buttons["复制推送标识"].exists)
        XCTAssertTrue(menu.buttons["重新生成推送地址"].exists)
        XCTAssertTrue(menu.buttons["使用示例"].exists, "the usage sheet needs an entry of its own")
        shot(app, "manage-menu")

        copy(app, menu.buttons["复制完整地址"], confirms: "推送地址已复制")
        XCTAssertFalse(app.buttons["pushExample.copy"].waitForExistence(timeout: 2), "copying must not open the sheet")

        app.buttons["home.push.manage"].tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        copy(app, menu.buttons["复制推送标识"], confirms: "推送标识已复制")
        XCTAssertFalse(app.buttons["pushExample.copy"].waitForExistence(timeout: 2), "copying must not open the sheet")

        app.buttons["home.push.manage"].tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.buttons["使用示例"].tap()
        let sheet = usageSheet(in: app)
        XCTAssertTrue(sheet.address.label.contains(fixtureIdentity))
        shot(app, "usage-sheet")

        copy(app, sheet.copyAddress, confirms: "推送地址已复制", shot: "sheet-copy-confirmed")
        XCTAssertTrue(sheet.copyAddress.exists, "copying inside the sheet keeps it open")
    }

    // MARK: - Settings > 推送通道

    func testChannelPageCopiesPlainAndHasAUsageExamplesButton() {
        // The channel page's copy buttons follow the real registration flag,
        // so this test goes through "启用通知" rather than the ready fixture.
        let app = launch(state: "ready")
        let enable = app.buttons["home.push.enable"]
        XCTAssertTrue(enable.waitForExistence(timeout: 15))
        enable.tap()
        XCTAssertTrue(app.buttons["home.push.copy"].waitForExistence(timeout: 15), "enabling must make the address copyable")
        _ = shownAddress(in: app)
        openChannelPage(app)

        let copyAddress = app.buttons["pushChannels.copyAddress"]
        let copyKey = app.buttons["pushChannels.copyKey"]
        let examples = app.buttons["pushChannels.examples"]
        XCTAssertTrue(makeVisible(copyAddress, in: app))
        XCTAssertTrue(makeVisible(copyKey, in: app))
        XCTAssertTrue(makeVisible(examples, in: app), "the usage sheet needs an entry of its own")
        shot(app, "channel-page")

        copy(app, copyAddress, confirms: "已复制 官方 Drel 的完整地址", shot: "channel-copy-confirmed")
        XCTAssertFalse(app.buttons["pushExample.copy"].waitForExistence(timeout: 2), "copying must not open the sheet")

        copy(app, copyKey, confirms: "已复制推送标识")
        XCTAssertFalse(app.buttons["pushExample.copy"].waitForExistence(timeout: 2), "copying must not open the sheet")

        examples.tap()
        let sheet = usageSheet(in: app)
        // The page reads the identity from the identity store, which the home
        // card's fixture does not touch, so the key here is the store's own.
        XCTAssertNotNil(
            sheet.address.label.range(
                of: #"^https://api\.drel\.app/[A-Za-z0-9_-]+$"#, options: .regularExpression
            ),
            sheet.address.label
        )
        copy(app, sheet.copyAddress, confirms: "推送地址已复制", shot: "channel-sheet-copy-confirmed")
    }

    // MARK: - Helpers

    private func launch(state: String = "initial-ready") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--UITesting", "-UITesting",
            // The card must show the official channel whatever an earlier test
            // or run left paired on this simulator.
            "--reset-self-hosted-push",
            "-AppleLanguages", "(zh-Hans)",
            "-AppleLocale", "zh_CN"
        ]
        app.launchEnvironment = [
            "AppleLanguages": "(zh-Hans)",
            "AppleLocale": "zh_CN",
            "WBK_OFFICIAL_PUSH_TEST_STATE": state,
            "WBK_OFFICIAL_PUSH_TEST_IDENTITY": fixtureIdentity
        ]
        app.launch()
        return app
    }

    private struct UsageSheet {
        let address: XCUIElement
        let copyAddress: XCUIElement
    }

    private func usageSheet(in app: XCUIApplication) -> UsageSheet {
        let copyAddress = app.buttons["pushExample.copyAddress"]
        XCTAssertTrue(copyAddress.waitForExistence(timeout: 5))
        return UsageSheet(address: app.staticTexts["pushExample.address"], copyAddress: copyAddress)
    }

    private func shownAddress(in app: XCUIApplication) -> String {
        let address = app.descendants(matching: .any).matching(identifier: "home.push.address").firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 15))
        return address.label.replacingOccurrences(of: "我的推送地址 ", with: "")
    }

    private func openChannelPage(_ app: XCUIApplication) {
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 15))
        // The tab carries an identifier; on the iOS 27 runtime XCUITest does
        // not expose its title (the smoke tests look it up the same way).
        let byIdentifier = tabBar.buttons["tab.settings"]
        let tab = byIdentifier.waitForExistence(timeout: 2) ? byIdentifier : tabBar.buttons["设置"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        tab.tap()
        let row = app.staticTexts["推送通道"].firstMatch
        var attempts = 0
        while !(row.exists && row.isHittable) && attempts < 8 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(app.navigationBars["推送通道"].waitForExistence(timeout: 10))
    }

    private func makeVisible(_ target: XCUIElement, in app: XCUIApplication) -> Bool {
        for _ in 0..<8 {
            if target.exists, target.isHittable { return true }
            app.swipeUp()
        }
        return target.exists
    }

    /// Taps a copy control and asserts what is lasting: that the tap wrote a
    /// new generation to the pasteboard, and (at the call sites) that nothing
    /// opened. `confirms` names the HUD the control shows.
    ///
    /// The HUD is recorded in the screenshot, not asserted. It leaves after
    /// 1.5 s, and an accessibility snapshot of this app answers with the state
    /// at the end of a good second on a loaded machine: a lookup begun after
    /// the tap answered after the HUD was gone every time the usage sheet was
    /// up (three runs), and looking from a background thread beside the tap
    /// trips XCUITest's activity tracking ("Activity cannot be used after its
    /// scope has completed"). Pixels are taken at once, and the host keeps
    /// the pictures with the rest of the record.
    private func copy(_ app: XCUIApplication, _ control: XCUIElement, confirms text: String, shot name: String? = nil) {
        let generation = armPasteboard()
        control.tap()
        if let name { shot(app, name) }
        XCTAssertTrue(pasteboardChanged(since: generation), "copy must write to the pasteboard (confirmation: \(text))")
    }

    /// Writes a known value and returns the pasteboard's generation, so a
    /// later copy shows as a new generation.
    private func armPasteboard() -> Int {
        UIPasteboard.general.string = "push-address-copy-test:stale"
        return UIPasteboard.general.changeCount
    }

    private func pasteboardChanged(since generation: Int) -> Bool {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if UIPasteboard.general.changeCount > generation { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return UIPasteboard.general.changeCount > generation
    }

    /// Taken once the caller's condition has been met; no time of its own.
    private func shot(_ app: XCUIApplication, _ name: String) {
        let screenshot = app.screenshot()
        let path = "/tmp/drel-push-copy-\(name).png"
        try? screenshot.image.pngData()?.write(to: URL(fileURLWithPath: path))
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = URL(fileURLWithPath: path).lastPathComponent
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
