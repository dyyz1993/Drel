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

        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "sensors")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()

        let detail = app.scrollViews["sdkLab.interface"]
        XCTAssertTrue(detail.waitForExistence(timeout: 10))

        let call = app.webViews.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "调用")).firstMatch
        XCTAssertTrue(call.waitForExistence(timeout: 15), "the bundled demo page must load and arm its call button")
        // The sheet a selection used to present appears one beat after the push.
        XCTAssertFalse(
            app.sheets.firstMatch.waitForExistence(timeout: 1),
            "selecting an interface must not present a sheet over its detail"
        )

        app.buttons["返回"].firstMatch.tap()
        XCTAssertTrue(directory.waitForExistence(timeout: 5))

        app.buttons["首页"].firstMatch.tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
    }
}
