import XCTest

/// The yellow「使用前须知」notice above an interface's device card.
///
/// The notice has to be seen to be trusted: each test scrolls it into view
/// and keeps a full-screen capture, in light and in dark mode, for one
/// interface that needs a system permission, one that needs a real device,
/// and one that needs nothing and therefore shows no notice at all.
final class SDKLabPreconditionsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private var notice: XCUIElement { app.descendants(matching: .any)["sdkLab.preconditions"].firstMatch }
    /// The page's call area; it exists once the detail card has laid out.
    private var callArea: XCUIElement { app.descendants(matching: .any)["sdkLab.call"].firstMatch }

    /// Opens the lab and one interface. `query` is typed into the directory
    /// search and must match the row's symbol.
    private func open(_ query: String, appearance: XCUIDevice.Appearance) {
        XCUIDevice.shared.appearance = appearance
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

        let entry = app.descendants(matching: .any)["pwaHome.sdkLab"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()

        let search = app.textFields["sdkLab.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText(query)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", query)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the directory lists \(query)")
        row.tap()
        XCTAssertTrue(app.scrollViews["sdkLab.interface"].waitForExistence(timeout: 10))
    }

    /// Brings the notice (and the top of the device card under it) into view,
    /// clear of the navigation bar.
    private func reveal(_ element: XCUIElement) {
        let scroll = app.scrollViews["sdkLab.interface"]
        var tries = 0
        while tries < 10 {
            if element.exists, element.isHittable, element.frame.minY > 120 { return }
            if element.exists, element.frame.minY < 120, element.frame.minY > 0 {
                scroll.swipeDown()
            } else {
                scroll.swipeUp()
            }
            tries += 1
        }
        XCTAssertTrue(element.isHittable, "the notice never came into view")
    }

    private func capture(_ name: String) {
        // Give the scroll view a beat to settle before the capture.
        let settle = XCTestExpectation(description: "scroll settles")
        XCTWaiter().wait(for: [settle], timeout: 0.8)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func rows(of element: XCUIElement) -> [String] {
        element.descendants(matching: .any).allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }
    }


    // MARK: - The three notices

    private func checkMicrophoneNotice(_ appearance: XCUIDevice.Appearance, named shot: String) {
        open("audioLevel", appearance: appearance)
        XCTAssertTrue(notice.waitForExistence(timeout: 5), "audioLevel needs the microphone, so it shows the notice")
        reveal(notice)
        let lines = rows(of: notice)
        XCTAssertEqual(lines.first, "使用前须知", "VoiceOver meets the heading first")
        XCTAssertTrue(lines.contains { $0.contains("首次点击弹出麦克风授权") }, "rows were: \(lines)")
        XCTAssertTrue(lines.contains { $0.contains("需要 Drel 1.5.2 (138) 及以上") }, "rows were: \(lines)")
        // The notice sits above the device card it is about.
        XCTAssertTrue(callArea.waitForExistence(timeout: 10))
        XCTAssertLessThan(notice.frame.maxY, callArea.frame.minY, "the notice comes before the device card")
        capture(shot)
    }

    private func checkRealDeviceNotice(_ appearance: XCUIDevice.Appearance, named shot: String) {
        open("sensors", appearance: appearance)
        XCTAssertTrue(notice.waitForExistence(timeout: 5), "sensors needs a real device, so it shows the notice")
        reveal(notice)
        let lines = rows(of: notice)
        XCTAssertEqual(lines.first, "使用前须知")
        XCTAssertTrue(lines.contains { $0.contains("需要真机") && $0.contains("Gyroscope not available") }, "rows were: \(lines)")
        capture(shot)
    }

    private func checkNoNotice(_ appearance: XCUIDevice.Appearance, named shot: String) {
        open("DrelRuntime", appearance: appearance)
        // Wait for the page to render the card before judging the notice.
        XCTAssertTrue(callArea.waitForExistence(timeout: 60), "the detail card must render before the notice is judged")
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 60), "the online demo page must load")
        XCTAssertFalse(notice.exists, "runtime has no precondition, so no notice is shown")
        capture(shot)
    }

    func testMicrophoneNoticeLight() { checkMicrophoneNotice(.light, named: "preconditions-light-audioLevel") }
    func testMicrophoneNoticeDark() { checkMicrophoneNotice(.dark, named: "preconditions-dark-audioLevel") }
    func testRealDeviceNoticeLight() { checkRealDeviceNotice(.light, named: "preconditions-light-sensors") }
    func testRealDeviceNoticeDark() { checkRealDeviceNotice(.dark, named: "preconditions-dark-sensors") }
    func testNoNoticeWhenNothingIsRequiredLight() { checkNoNotice(.light, named: "preconditions-light-runtime") }
    func testNoNoticeWhenNothingIsRequiredDark() { checkNoNotice(.dark, named: "preconditions-dark-runtime") }
}
