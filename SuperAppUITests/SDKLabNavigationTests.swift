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
            "--reset-default-startup-app",
            "-AppleLanguages", "(zh-Hans)",
            "-AppleLocale", "zh_CN"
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
        // The page names its button after the interface (短振动); it stopped
        // being a plain 调用 button when the shapes arrived (3f28d17).
        let call = app.webViews.buttons.firstMatch
        XCTAssertTrue(call.waitForExistence(timeout: 120), "the online demo page must load and arm its call button")
        // The「使用前须知」notice above the card pushes the button down; a tap
        // on a control under the home indicator goes nowhere.
        if call.frame.maxY > app.windows.firstMatch.frame.maxY - 140 { app.swipeUp() }
        call.tap()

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
        // ask first; the lab page is host-owned, so the call runs on the tap
        // and no panel appears. The simulator has no gyroscope, so the call
        // ends in「调用失败」with the handler's own「not available」— which is
        // still the proof that matters: the call reached the handler. On a
        // device the same call succeeds.
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "sensors")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()

        // The sensor card's button is 开始 / 停止 (page 2.3.0), not 调用.
        let call = app.webViews.buttons.firstMatch
        XCTAssertTrue(call.waitForExistence(timeout: 120), "the online demo page must load and arm its call button")
        // The「使用前须知」notice above the card pushes the button down; a tap
        // on a control under the home indicator goes nowhere.
        if call.frame.maxY > app.windows.firstMatch.frame.maxY - 140 { app.swipeUp() }
        call.tap()

        let status = app.staticTexts["sdkLab.deviceStatus"]
        // The status line only exists once the request reached the host,
        // which under load can be after the tap returned.
        XCTAssertTrue(status.waitForExistence(timeout: 15), "the tap must reach the host")
        let settled = NSPredicate(format: "label IN %@", ["Drel 已返回", "调用失败"])
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: settled, object: status)], timeout: 15), .completed,
                       "the call must reach the handler on the host-owned lab page, status was: \(status.label)")
        if status.label == "调用失败" {
            let response = app.staticTexts["sdkLab.response"].firstMatch
            let text = response.exists ? response.label : ""
            XCTAssertTrue(text.contains("not available"),
                          "on the simulator the only acceptable failure is the missing hardware, got: \(text.prefix(200))")
        }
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

    /// The example page itself must reach the SDK from inside the panel.
    /// On build 180 the panel's web view carried no `window.BarkBridge`, so
    /// 开始充能 answered「这个页面要在 Drel 里打开才能读取陀螺仪」while
    /// running inside Drel. With the bridge script installed the page gets a
    /// real answer: on a device the button turns into 充能中…转动手机; on the
    /// simulator, which has no gyroscope, the page reports the handler's own
    /// error. Either way it must not say it has to be opened in Drel.
    func testTheExampleInThePanelCanCallTheBridge() {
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

        let open = app.buttons["sdkLab.example.sheet.gyro-charge"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        XCTAssertTrue(app.buttons["DrelHostPage.close"].waitForExistence(timeout: 10), "the example panel is on screen")

        // The example page is online; its button only exists once it loaded.
        let start = app.webViews.buttons["开始充能"]
        XCTAssertTrue(start.waitForExistence(timeout: 60), "the online example page must load")
        start.tap()

        let web = app.webViews.firstMatch
        // The page's own texts: 充能中 when the stream started (a device),
        // 未能启动陀螺仪… when the handler answered with an error (the
        // simulator has no gyroscope). Either proves the page reached the
        // bridge. 「要在 Drel 里打开」is what it says when it did not.
        let texts = web.staticTexts
        let answered = texts.matching(
            NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", "充能中", "未能启动陀螺仪")
        ).firstMatch
        XCTAssertTrue(answered.waitForExistence(timeout: 20),
                      "the example page must get an answer from the bridge through the panel")
        XCTAssertFalse(texts.matching(NSPredicate(format: "label CONTAINS %@", "要在 Drel 里打开")).firstMatch.exists,
                       "the page still believes it is not running inside Drel — the bridge script is missing")
        XCTAssertFalse(app.buttons["pwa.permission.cancel"].waitForExistence(timeout: 1),
                       "the example page is host-owned: no consent panel for sensors")

        app.buttons["DrelHostPage.close"].firstMatch.tap()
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

        // The capture card's button is「截图并标注」— it stopped being a plain
        // 调用 button when the shapes arrived (3f28d17) — so take the page's
        // own primary button.
        let call = app.webViews.buttons.firstMatch
        XCTAssertTrue(call.waitForExistence(timeout: 120), "the online demo page must load and arm its call button")
        call.tap()

        // Screenshots are a grant-based capability: on a third-party page the
        // branded consent panel comes first. The lab page is the host's own
        // page, so the tap runs the snapshot and goes straight to the host
        // annotation editor. The container is not itself an accessibility
        // element (that would hide its buttons), so wait for the editor's own
        // controls.
        let send = app.buttons["annotation.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 20), "the annotation editor must open on the captured image")
        XCTAssertFalse(app.buttons["pwa.permission.cancel"].waitForExistence(timeout: 1),
                       "the lab page is host-owned: no consent panel for captureScreenshot")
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

    /// `bluetooth` opened in build 183: its directory row runs a real call on
    /// the lab page. The Simulator has no Bluetooth hardware, so the handler
    /// answers `available: false` — `unknown` on the first call, before
    /// CoreBluetooth reports in, and `unsupported` in the state event that
    /// follows — which still proves the allowlist and the Bluetooth
    /// authorization let the call through.
    func testBluetoothReadsTheAdapterStateOnTheLabPage() {
        let entry = app.descendants(matching: .any)["pwaHome.sdkLab"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()

        let search = app.textFields["sdkLab.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("bluetooth")
        let row = app.buttons["sdkLab.interface.bluetooth"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()

        // Until the website ships the Bluetooth shape (lab page 2.1.0) the
        // page shows its generic button, labelled with the interface's name;
        // both run the same `getState` call.
        let call = app.webViews.buttons.matching(NSPredicate(format: "label IN %@", ["蓝牙", "扫描附近设备"])).firstMatch
        XCTAssertTrue(call.waitForExistence(timeout: 120), "the online demo page must load and arm its call button")
        call.tap()

        let status = app.staticTexts["sdkLab.deviceStatus"]
        let returned = NSPredicate(format: "label == %@", "Drel 已返回")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: returned, object: status)], timeout: 15), .completed,
                       "the bluetooth call must reach its handler on the online lab page, status was: \(status.label)")
        let response = app.staticTexts["sdkLab.response"].firstMatch
        let text = response.exists ? response.label : ""
        XCTAssertTrue(text.contains("\"available\":false"), "the Simulator has no Bluetooth hardware, got: \(text.prefix(200))")
        XCTAssertTrue(text.contains("\"state\":\"unsupported\"") || text.contains("\"state\":\"unknown\""),
                      "getState must answer with the adapter state, got: \(text.prefix(200))")
        XCTAssertFalse(app.buttons["pwa.permission.cancel"].waitForExistence(timeout: 1),
                       "the lab page is host-owned: no consent panel for bluetooth")

        // Kept with the result bundle: what the Bluetooth card looks like on
        // the Simulator after the call, in whichever appearance is running.
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "sdkLab.bluetooth.after-getState"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
