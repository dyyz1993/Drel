import XCTest

/// Fast-login end to end against the live shanbox VOT test gateway: import the gateway,
/// open VOT, approve the native consent once, land on the logged-in workspace, then
/// relaunch and reopen without a second consent (the stored grant is reused).
final class VOTDrelOAuthUITests: XCTestCase {
    private var app: XCUIApplication!
    private let votAppID = "app.vot.shanbox.drel.19930810.xyz"

    private let shanboxGateway = """
    {"schemaVersion":"1","id":"vot-shanbox-gateway","displayName":"VOT shanbox","baseURL":"https://vot-shanbox.shanbox.19930810.xyz:8443","healthEndpoint":"/health","manifestEndpoint":"/api/v1/html-apps","publicKeyId":"shanbox-vot-1","publicKey":"ySwENoUXnqOci3xjyHuVoUz8GUSXrO2lr4rSbKh4XYA"}
    """

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--UITesting", "-UITesting", "--uitest-reset-oauth"]
        app.launchEnvironment = [
            "AppleLanguages": "(zh-Hans)",
            "AppleLocale": "zh_CN"
        ]
    }

    func testUnpairedConsentLogsInAndRelaunchReusesGrant() {
        // 1. Import and activate the signed shanbox gateway (its manifest carries `authorization`).
        app.launchEnvironment["WBK_GATEWAY_UI_PAYLOAD"] = shanboxGateway
        app.launch()
        openGatewayManagement()
        XCTAssertTrue(app.textViews["gateway.input"].exists)
        app.buttons["gateway.validate"].tap()
        XCTAssertTrue(element("gateway.report").waitForExistence(timeout: 30), "Gateway validation report should appear")
        let activate = app.buttons["启用此网关"]
        XCTAssertTrue(makeVisible(activate), "Activate button should be reachable")
        activate.tap()

        // 2. Fresh launch on the activated gateway, then open VOT from its catalog entry.
        app.terminate()
        app.launch()
        openVOT()

        // 3. Opening without any pairing parameter raises the native consent exactly once.
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 90), "Consent alert should appear for an unpaired open")
        XCTAssertTrue(alert.label.contains("VOT"), "Unexpected alert: \(alert.label)")
        // The title names the app; the resource origin lives in the alert message.
        let originText = alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "vot-shanbox.shanbox.19930810.xyz")).firstMatch
        XCTAssertTrue(originText.waitForExistence(timeout: 5), "Alert must name the shanbox resource, got: \(alert.staticTexts.allElementsBoundByIndex.map(\.label))")
        alert.buttons["允许"].tap()

        // 4. The workspace shell replaces the login card once the grant is stored.
        XCTAssertTrue(waitForLoggedInWorkspace(timeout: 90), "VOT should show the logged-in workspace after consent")
        XCTAssertFalse(app.alerts.firstMatch.exists)

        // 5. Relaunch (no import payload, no reset) and reopen: the grant is reused silently.
        app.launchArguments = ["--UITesting", "-UITesting"]
        app.terminate()
        app.launch()
        openVOT()
        XCTAssertTrue(waitForLoggedInWorkspace(timeout: 90), "Reopen should land on the logged-in workspace")
        XCTAssertFalse(app.alerts.firstMatch.exists, "Reopen must reuse the grant without a second consent")
    }

    private func openVOT() {
        let appsTab = app.tabBars.firstMatch.buttons["tab.apps"]
        XCTAssertTrue(appsTab.waitForExistence(timeout: 10), "Missing apps tab")
        appsTab.tap()
        let manage = element("pwaHome.manageApps")
        if manage.waitForExistence(timeout: 5), manage.isHittable {
            manage.tap()
        } else {
            XCTAssertTrue(element("pwaHome.emptyApps").waitForExistence(timeout: 5))
            element("pwaHome.emptyApps").tap()
        }
        let browse = app.buttons["浏览全部应用"]
        XCTAssertTrue(browse.waitForExistence(timeout: 5), "App center should offer the full catalog")
        browse.tap()
        let row = app.buttons["pwaCatalog.app.\(votAppID)"]
        XCTAssertTrue(makeVisible(row), "VOT should be listed in the shanbox catalog")
        row.tap()
        let open = app.buttons["pwaCatalog.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 5), "Catalog detail should offer open")
        open.tap()
        XCTAssertTrue(element("browserManager.webView").waitForExistence(timeout: 30), "VOT should open in the app browser")
    }

    /// `#app` starts `hidden`: its header ("我的工作台") and the empty-state "新建机器人"
    /// action only enter the accessibility tree after the Drel grant succeeds and the
    /// login card ("正在通过 Drel 授权连接…") is hidden.
    private func waitForLoggedInWorkspace(timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        let workspaceHeader = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "我的工作台")).firstMatch
        let newBot = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "新建机器人")).firstMatch
        while Date() < deadline {
            if workspaceHeader.exists || newBot.exists {
                return true
            }
            _ = app.alerts.firstMatch.waitForExistence(timeout: 1)
        }
        return false
    }

    private func openGatewayManagement() {
        let appsTab = app.tabBars.firstMatch.buttons["tab.apps"]
        XCTAssertTrue(appsTab.waitForExistence(timeout: 10), "Missing apps tab")
        appsTab.tap()
        XCTAssertTrue(element("pwaHome.manageApps").waitForExistence(timeout: 5))
        element("pwaHome.manageApps").tap()
        let serviceManagement = app.buttons["管理应用服务"]
        if serviceManagement.waitForExistence(timeout: 2) {
            serviceManagement.tap()
        }
        XCTAssertTrue(element("gateway.table").waitForExistence(timeout: 5))
    }

    private func makeVisible(_ target: XCUIElement) -> Bool {
        for _ in 0..<8 {
            if target.exists, target.isHittable { return true }
            app.swipeUp()
        }
        return target.exists
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }
}
