import Foundation
import XCTest

/// Stored push content end to end on the simulator (ADR-0008). A real Go
/// relay runs on this Mac; it holds four pieces of long content, and four
/// notifications that carry only a reference reach the inbox. Each message
/// opens from the gateway — then from the cache with the relay stopped.
/// `tools/verify-drel-stored-content-simulator.sh` drives the other side: it
/// pairs this phone with the relay, writes the notifications to the seed file
/// the app stores at launch, and watches the simulator pasteboard for the
/// markers this test leaves to stop and restart the relay.
final class StoredContentUITests: XCTestCase {

    let app = XCUIApplication()
    private let capturePath = ProcessInfo.processInfo.environment["DREL_STORED_CAPTURE_PATH"] ?? "/tmp/drel-stored-content-e2e"
    static let relay = "http://127.0.0.1:18090"

    override func setUpWithError() throws {
        continueAfterFailure = false
        setupInterruptionMonitor()
        app.terminate()
        app.launchArguments = [
            "--UITesting", "-UITesting",
            "--seed-stored-content-inbox=\(capturePath)/seed.json"
        ]
        app.launchEnvironment = ["AppleLanguages": "(zh-Hans)", "AppleLocale": "zh_CN"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
    }

    override func tearDown() {
        XCUIDevice.shared.appearance = .light
        app.terminate()
    }

    private func setupInterruptionMonitor() {
        addUIInterruptionMonitor(withDescription: "Paste Permission") { alert in
            for title in ["允许粘贴", "Allow Paste", "不允许粘贴", "Don't Allow"] where alert.buttons[title].exists {
                alert.buttons[title].tap()
                return true
            }
            return false
        }
        addUIInterruptionMonitor(withDescription: "System Alert") { alert in
            for title in ["好", "OK"] where alert.buttons[title].exists {
                alert.buttons[title].tap()
                return true
            }
            return false
        }
    }

    // MARK: - Helpers

    /// Tells the script the next step. It polls `simctl pbpaste`.
    private func mark(_ text: String) {
        UIPasteboard.general.string = text
    }

    private func shot(_ name: String) {
        saveShot(name)
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The same screen in dark mode, then back to light.
    private func shotInDark(_ name: String) {
        XCUIDevice.shared.appearance = .dark
        defer { XCUIDevice.shared.appearance = .light }
        waitUntil { self.hasDarkBackground() == true }
        saveShot(name)
        XCUIDevice.shared.appearance = .light
        waitUntil { self.hasDarkBackground() == false }
    }

    // The device setting changes before the app has drawn the new appearance.
    // These fixtures have a full-screen, theme-dependent background.
    private func hasDarkBackground() -> Bool? {
        guard let image = app.screenshot().image.cgImage,
              let sample = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                     bytesPerRow: 1, space: CGColorSpaceCreateDeviceGray(),
                                     bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let pixel = sample.data else { return nil }
        sample.interpolationQuality = .high
        sample.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return pixel.load(as: UInt8.self) < 128
    }

    private func saveShot(_ name: String) {
        let directory = URL(fileURLWithPath: capturePath, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let screenshot = app.screenshot()
        let path = directory.appendingPathComponent(name + ".png").path
        try? screenshot.image.pngData()?.write(to: URL(fileURLWithPath: path))
    }

    private func tapTabNamed(_ name: String) {
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 15), "Tab bar should exist")
        let tab = tabBar.buttons[name]
        XCTAssertTrue(tab.waitForExistence(timeout: 5), "Tab '\(name)' should exist")
        tab.tap()
        XCTAssertTrue(app.segmentedControls["inbox.displayMode"].waitForExistence(timeout: 15))
    }

    private func waitUntil(timeout: TimeInterval = 10, _ condition: @escaping () -> Bool) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: timeout), .completed)
    }

    /// The inbox row of a message, by its title: the title label itself,
    /// wherever the row's own accessibility label puts it.
    private func inboxRow(_ title: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    /// Waits for the message (the app stores the seeded ones at launch),
    /// then scrolls the list until its row is on screen — rows that are off
    /// screen are not in the accessibility tree at all.
    private func openMessage(_ title: String, timeout: TimeInterval = 120) {
        let row = inboxRow(title)
        let deadline = Date().addingTimeInterval(timeout)
        var swipes = 0
        while Date() < deadline && !row.waitForExistence(timeout: 0.5) {
            app.tables.firstMatch.swipeUp()
            swipes += 1
            // Reach the bottom, start over from the top.
            if swipes % 10 == 0 { for _ in 0..<10 { app.tables.firstMatch.swipeDown() } }
        }
        XCTAssertTrue(row.exists, "Message '\(title)' should be in the inbox")
        row.tap()
        waitUntil { !self.app.segmentedControls["inbox.displayMode"].exists }
    }

    private func back() {
        let backButton = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.tap()
        XCTAssertTrue(app.segmentedControls["inbox.displayMode"].waitForExistence(timeout: 10))
    }

    /// The inbox opens on its「未读」segment; once everything has been read
    /// that list is empty, so a message is looked up on「最近」.
    private func showRecent() {
        let recent = app.segmentedControls["inbox.displayMode"].buttons["最近"]
        XCTAssertTrue(recent.waitForExistence(timeout: 5), "the inbox should have a「最近」segment")
        recent.tap()
        waitUntil { recent.isSelected }
    }

    /// The message's web view, once it shows `phrase`.
    private func webView(showing phrase: String, timeout: TimeInterval = 30) -> XCUIElement {
        let web = app.webViews["message.detail.markdown"]
        let text = web.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", phrase)).firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: 10), "the message should render in the web view")
        XCTAssertTrue(text.waitForExistence(timeout: timeout), "the web view should show '\(phrase)'")
        return text
    }

    private func statusLabel() -> XCUIElement {
        app.staticTexts["message.detail.storedContent.status"]
    }

    /// Waits until the relay answers `/health` — or stops answering.
    private func waitForRelay(up: Bool) {
        waitUntil(timeout: 60) {
            var responds = false
            var request = URLRequest(url: URL(string: Self.relay + "/health")!)
            request.timeoutInterval = 2
            let semaphore = DispatchSemaphore(value: 0)
            URLSession.shared.dataTask(with: request) { _, response, _ in
                responds = (response as? HTTPURLResponse)?.statusCode == 200
                semaphore.signal()
            }.resume()
            return semaphore.wait(timeout: .now() + 3) == .success && responds == up
        }
    }

    // MARK: - The journey

    func testMarkdownHtmlPackageAndOfflineStates() throws {
        // The script paired this phone with the relay before launching the
        // app (configuration, reader token and key are in its defaults) and
        // wrote the four notifications to the seed file: the app stores them
        // through the foreground mapper at launch.
        tapTabNamed("通知")

        // An HTML page, opened while the relay is up.
        openMessage("网页 E2E B")
        _ = webView(showing: "HTML-BODY-E2E-B")
        shot("02-html")
        back()

        // A package: unpacked, then opened from its directory.
        openMessage("应用包 E2E C")
        waitUntil { self.statusLabel().exists && self.statusLabel().label.contains("可以离线打开") }
        XCTAssertTrue(
            statusLabel().label.contains("可以离线打开"), "a downloaded package says so, got: \(statusLabel().label)")
        shot("03-package-card")
        shotInDark("03b-package-card-dark")
        let open = app.buttons["message.detail.storedContent.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.tap()
        let page = app.webViews["message.stored.page.web"]
        XCTAssertTrue(page.waitForExistence(timeout: 15))
        let pageText = page.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "PACKAGE-BODY-E2E-C")).firstMatch
        XCTAssertTrue(pageText.waitForExistence(timeout: 15), "the package page should show its content")
        shot("04-package-page")
        let close = app.buttons["message.stored.page.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        waitUntil { !page.exists && open.isHittable }
        back()

        // A markdown report, opened while the relay is up.
        openMessage("周报 E2E A")
        _ = webView(showing: "MARKDOWN-BODY-E2E-A")
        shot("05-markdown")
        shotInDark("05b-markdown-dark")
        back()

        // The relay goes away. A message never fetched says it needs a
        // connection and offers to retry; one already fetched still opens.
        mark("DREL_E2E:RELAY_OFF")
        waitForRelay(up: false)
        openMessage("周报 E2E D")
        waitUntil { self.statusLabel().exists && self.statusLabel().label.contains("需要联网查看") }
        XCTAssertTrue(statusLabel().label.contains("需要联网查看"), "expected the offline state, got: \(statusLabel().label)")
        XCTAssertTrue(app.buttons["message.detail.storedContent.retry"].waitForExistence(timeout: 5))
        shot("06-offline")
        shotInDark("06b-offline-dark")

        mark("DREL_E2E:RELAY_ON")
        waitForRelay(up: true)
        app.buttons["message.detail.storedContent.retry"].tap()
        _ = webView(showing: "MARKDOWN-BODY-E2E-D")
        shot("07-retried")
        back()

        mark("DREL_E2E:RELAY_OFF")
        waitForRelay(up: false)
        showRecent()
        openMessage("周报 E2E A")
        _ = webView(showing: "MARKDOWN-BODY-E2E-A")
        shot("08-cached-offline")
        mark("DREL_E2E:DONE")
    }
}
