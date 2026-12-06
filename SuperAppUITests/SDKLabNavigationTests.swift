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
        XCTAssertTrue(call.waitForExistence(timeout: 60), "the online demo page must load and arm its call button")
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

    /// The lab page is the host's own page (no gateway-signed manifest), so
    /// the host vouches for it: a grant-based action runs without the consent
    /// panel. WebBridgeKit 1.5.4–1.5.7 made that explicit; until then the
    /// lab asked on every `sensors` call, which read as "the SDK is locked".
    func testGrantBasedActionRunsOnTheLabPageWithoutAsking() {
        let entry = app.descendants(matching: .any)["pwaHome.sdkLab"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()

        // `sensors` reads a data stream. On a third-party page this would
        // ask first; the lab page is host-owned, so the stream starts on the
        // tap and no panel appears.
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "sensors")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()

        let call = app.webViews.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "调用")).firstMatch
        XCTAssertTrue(call.waitForExistence(timeout: 60), "the online demo page must load and arm its call button")
        call.tap()

        let status = app.staticTexts["sdkLab.deviceStatus"]
        let returned = NSPredicate(format: "label == %@", "Drel 已返回")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: returned, object: status)], timeout: 15), .completed,
                       "a grant-based action must run on the host-owned lab page, status was: \(status.label)")
        XCTAssertFalse(app.buttons["pwa.permission.cancel"].waitForExistence(timeout: 1),
                       "the consent panel must not appear for the host's own page")
    }

    /// An example opens in the host's own draggable panel: 80% of the height,
    /// a 全屏 button that expands it in place, and a close that returns to
    /// the interface it was opened from.
    func testExampleOpensInTheDraggablePanelAndClosesBackToTheInterface() {
        let entry = app.descendants(matching: .any)["pwaHome.sdkLab"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()

        let search = app.textFields["sdkLab.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("sensors")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "sensors")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()

        // The examples live on the website; their button only appears once
        // the card has rendered.
        let open = app.buttons["sdkLab.example.sheet.gyro-charge"]
        XCTAssertTrue(open.waitForExistence(timeout: 10), "the sensors entry lists the gyro example")
        open.tap()

        let fullscreen = app.buttons["DrelHostPage.fullscreen"]
        XCTAssertTrue(fullscreen.waitForExistence(timeout: 10), "the example panel is on screen")
        let close = app.buttons["DrelHostPage.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        fullscreen.tap()
        // Expanded in place: the same panel stays, only its expand button goes.
        let expanded = NSPredicate(format: "exists == false")
        XCTAssertEqual(
            XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: expanded, object: fullscreen)], timeout: 5),
            .completed,
            "fullscreen hides the 全屏 button"
        )
        XCTAssertTrue(close.exists, "the panel stays after expanding")

        close.firstMatch.tap()
        XCTAssertTrue(open.waitForExistence(timeout: 10), "closing returns to the interface detail")
        XCTAssertFalse(close.exists, "the panel is gone")
    }

    func testCaptureScreenshotRunsThroughConsentAndTheAnnotationEditor() {
        let entry = app.descendants(matching: .any)["pwaHome.sdkLab"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()

        // Narrow the directory to the capture entry so the row sits where the
        // list can tap it.
        let search = app.textFields["sdkLab.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("capture")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "captureScreenshot")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()

        let call = app.webViews.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "调用")).firstMatch
        XCTAssertTrue(call.waitForExistence(timeout: 60), "the online demo page must load and arm its call button")
        call.tap()

        // Screenshots are a grant-based capability: the branded consent panel
        // comes first, and nothing is captured until the user allows it.
        let allow = app.buttons["pwa.permission.scope.once"]
        XCTAssertTrue(allow.waitForExistence(timeout: 10), "captureScreenshot must show the consent panel")
        allow.tap()

        // Allowing runs the snapshot and hands it to the host annotation editor.
        // The container is not itself an accessibility element (that would hide
        // its buttons), so wait for the editor's own controls.
        let send = app.buttons["annotation.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 10), "the annotation editor must open on the captured image")
        XCTAssertTrue(app.buttons["annotation.tool.rect"].exists)
        XCTAssertTrue(app.buttons["annotation.tool.text"].exists)

        // Send without marking: the fast path the user asked for.
        send.tap()

        let status = app.staticTexts["sdkLab.deviceStatus"]
        let returned = NSPredicate(format: "label == %@", "Drel 已返回")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: returned, object: status)], timeout: 20), .completed,
                       "sending from the editor must deliver the encoded image back to the page, status was: \(status.label)")
        // The response label is truncated by the accessibility tree, so assert
        // on the parts that describe the capture rather than the blob URL.
        let response = app.staticTexts["sdkLab.response"].firstMatch
        let text = response.exists ? response.label : ""
        XCTAssertTrue(text.contains("\"format\":\"webp\""), "the default format is WebP, got: \(text.prefix(200))")
        XCTAssertTrue(text.contains("\"lossless\":true"), "quality 1 with WebP must be lossless, got: \(text.prefix(200))")
        XCTAssertTrue(text.contains("\"height\":"), "the page must receive the image dimensions, got: \(text.prefix(200))")
    }
}
