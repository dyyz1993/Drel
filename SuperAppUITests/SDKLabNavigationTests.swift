import XCTest

final class SDKLabNavigationTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "--ui-testing",
            "--show-pwa-app-center",
            "--clear-last-session",
            "--reset-default-startup-app"
        ]
        app.launchEnvironment = ["AppleLanguages": "(zh-Hans)", "AppleLocale": "zh_CN"]
        app.launch()
    }

    func testOpeningAnInterfaceShowsItsDetailUnderASingleNavigationBar() {
        let entry = app.descendants(matching: .any)["pwaHome.sdkLab"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()

        let directory = app.collectionViews["sdkLab.directory"]
        XCTAssertTrue(directory.waitForExistence(timeout: 10))
        XCTAssertEqual(app.navigationBars.count, 1, "the lab must carry one navigation bar")

        // `vibrate` is a declaration-only action: on the host-owned page it
        // must run on the tap alone, with no consent panel.
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "vibrate")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()

        let detail = app.scrollViews["sdkLab.interface"]
        XCTAssertTrue(detail.waitForExistence(timeout: 10))

        // The demo page is loaded from the website (https://drel.app/lab/v1/),
        // so reaching an armed call button proves the online page loaded and
        // was allowed by the navigation policy.
        let call = app.webViews.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "调用")).firstMatch
        XCTAssertTrue(call.waitForExistence(timeout: 20), "the online demo page must load and arm its call button")
        // The sheet a selection used to present appears one beat after the push.
        XCTAssertFalse(
            app.sheets.firstMatch.waitForExistence(timeout: 1),
            "selecting an interface must not present a sheet over its detail"
        )

        // Tapping the page button is a real gesture on the lab page, so the
        // call must run end to end: the host vouches for the page (it has no
        // gateway-signed manifest) and the bridge answers with a result.
        call.tap()
        let status = app.staticTexts["sdkLab.deviceStatus"]
        let returned = NSPredicate(format: "label == %@", "Drel 已返回")
        let expectation = XCTNSPredicateExpectation(predicate: returned, object: status)
        let result = XCTWaiter().wait(for: [expectation], timeout: 15)
        XCTAssertEqual(result, .completed, "the vibrate call must succeed on the online lab page, status was: \(status.label)")
        XCTAssertFalse(app.alerts.firstMatch.exists, "a declaration-only action must not show a consent alert")

        app.buttons["返回"].firstMatch.tap()
        XCTAssertTrue(directory.waitForExistence(timeout: 5))

        app.buttons["首页"].firstMatch.tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
    }

    func testGrantBasedActionStillAsksBeforeRunningOnTheLabPage() {
        let entry = app.descendants(matching: .any)["pwaHome.sdkLab"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()

        // `sensors` reads a data stream, so the host-owned page does not get
        // it for free: the consent panel has to come first.
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "sensors")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()

        let call = app.webViews.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "调用")).firstMatch
        XCTAssertTrue(call.waitForExistence(timeout: 20), "the online demo page must load and arm its call button")
        call.tap()

        let panel = app.buttons["pwa.permission.cancel"]
        XCTAssertTrue(panel.waitForExistence(timeout: 10), "a grant-based action must show the consent panel on the lab page")
        panel.tap()

        let status = app.staticTexts["sdkLab.deviceStatus"]
        XCTAssertNotEqual(status.label, "Drel 已返回", "declining the panel must not run the call")
    }
}
