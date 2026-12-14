import XCTest

final class LayoutGuardTests: XCTestCase {

    let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launchArguments = ["--ui-testing"]
        app.launch()
        _ = app.tabBars.firstMatch.waitForExistence(timeout: 3)
    }

    private func navigateToTab(identifier: String, zhName: String, enName: String) {
        let tabBar = app.tabBars.firstMatch
        if tabBar.exists {
            let button = tabBar.buttons[identifier].exists
                ? tabBar.buttons[identifier]
                : (tabBar.buttons[zhName].exists ? tabBar.buttons[zhName] : tabBar.buttons[enName])
            if button.exists { button.tap() }
        } else {
            let button = app.buttons[identifier].exists
                ? app.buttons[identifier]
                : (app.buttons[zhName].exists ? app.buttons[zhName] : app.buttons[enName])
            if button.exists { button.tap() }
        }
    }

    private func checkVisibleElementsNoZeroFrame(on tab: String) {
        let visible = app.otherElements.allElementsBoundByIndex
        var checked = 0
        for v in visible where v.isHittable {
            XCTAssert(v.frame.width > 0 && v.frame.height > 0, "\(tab): element has zero frame")
            checked += 1
            if checked >= 20 { break }
        }
    }

    // MARK: - Combined Layout Checks

    func testPrimaryPagesRenderAfterColdLaunchAndTabSwitching() {
        let pages = [
            ("tab.apps", "pwaCenter.table"),
            ("tab.notifications", "InboxViewController"),
            ("tab.settings", "SettingsViewController"),
            ("tab.apps", "pwaCenter.table")
        ]
        for (tab, content) in pages {
            let button = app.buttons[tab]
            XCTAssertTrue(button.waitForExistence(timeout: 10))
            button.tap()
            assertPageHasVisibleArea(content)
            retainScreenshot(tab)
        }

        app.terminate()
        app.launch()
        assertPageHasVisibleArea("pwaCenter.table")
        XCTAssertTrue(app.buttons["home.push.copy"].isHittable || app.buttons["home.push.enable"].isHittable)
        retainScreenshot("home-relaunch")
    }

    func testHomeContentSurvivesOrientationChanges() {
        let originalOrientation = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = originalOrientation }
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            assertPageHasVisibleArea("pwaCenter.table")
            XCTAssertTrue(app.buttons["home.push.copy"].isHittable || app.buttons["home.push.enable"].isHittable)
            retainScreenshot("home-orientation-\(orientation.rawValue)")
        }
    }

    func testSceneURLRoutingPreservesContent() throws {
        guard #available(iOS 16.4, *) else {
            throw XCTSkip("Opening an app with a URL requires iOS 16.4")
        }
        app.open(URL(string: "webbridgekit://tab?index=2")!)
        assertPageHasVisibleArea("SettingsViewController")
        app.terminate()
        app.open(URL(string: "webbridgekit://tab?index=1")!)
        assertPageHasVisibleArea("InboxViewController")
    }

    private func assertPageHasVisibleArea(_ identifier: String) {
        let content = app.descendants(matching: .any)[identifier].firstMatch
        let visibleArea = NSPredicate { [self] _, _ in
            guard content.exists else { return false }
            let window = app.windows.firstMatch.frame
            let visible = content.frame.intersection(window)
            return visible.width > window.width / 2 && visible.height > window.height / 2
        }
        let expectation = XCTNSPredicateExpectation(predicate: visibleArea, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 10), .completed,
                       "\(identifier) must occupy visible content area, not a zero-height view")
    }

    private func retainScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testAppsLayoutIntegrity() {
        navigateToTab(identifier: "tab.apps", zhName: "应用", enName: "Apps")

        let cards = app.otherElements.matching(NSPredicate(format: "identifier == 'wbk_resource_card'")).allElementsBoundByIndex
        for card in cards.prefix(5) where card.isHittable {
            let h = card.frame.height
            XCTAssertGreaterThanOrEqual(h, 80, "Card height \(h) < 80")
            XCTAssertLessThanOrEqual(h, 140, "Card height \(h) > 140")
        }

        XCTAssertTrue(
            app.descendants(matching: .any)["pwaCenter.table"].waitForExistence(timeout: 3),
            "PWA app center should exist"
        )
        checkVisibleElementsNoZeroFrame(on: "Apps")

        let wbkButtons = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'wbk_'")).allElementsBoundByIndex
        for button in wbkButtons.prefix(10) where button.isHittable {
            let w = button.frame.width, h = button.frame.height
            guard w > 0, h > 0 else { continue }
            XCTAssertGreaterThanOrEqual(w, 44, "WBK button '\(button.identifier)' width \(w) < 44pt")
            XCTAssertGreaterThanOrEqual(h, 44, "WBK button '\(button.identifier)' height \(h) < 44pt")
        }
    }

    func testNotificationsLayoutIntegrity() {
        navigateToTab(identifier: "tab.notifications", zhName: "通知", enName: "Notifications")

        let searchField = app.otherElements["wbk_search_field"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 3), "Inbox search field should exist")
        let h = searchField.frame.height
        XCTAssertGreaterThanOrEqual(h, 36, "Search height \(h) too small")
        XCTAssertLessThanOrEqual(h, 50, "Search height \(h) too large")

        let windowFrame = app.windows.firstMatch.frame
        XCTAssertTrue(windowFrame.contains(searchField.frame), "Search field not fully visible")

        checkVisibleElementsNoZeroFrame(on: "Notifications")

        let screenWidth = windowFrame.width
        let pills = app.otherElements.matching(NSPredicate(format: "identifier BEGINSWITH 'filter_'")).allElementsBoundByIndex
        for pill in pills where pill.isHittable {
            XCTAssertLessThanOrEqual(pill.frame.maxX, screenWidth, "Filter pill extends beyond screen")
        }
    }

    func testSettingsLayoutIntegrity() {
        navigateToTab(identifier: "tab.settings", zhName: "设置", enName: "Settings")
        // SwiftUI's List root can be exposed as a container other than
        // `.other` on different simulator runtimes. The identifier is the
        // contract; do not couple this release guard to an AX element type.
        let settingsView = app.descendants(matching: .any)["SettingsViewController"]
        XCTAssertTrue(settingsView.waitForExistence(timeout: 3), "Settings view should exist")

        let rows = app.otherElements.matching(NSPredicate(format: "identifier BEGINSWITH 'settings.cell.'")).allElementsBoundByIndex
        for row in rows where row.isHittable {
            XCTAssertGreaterThanOrEqual(row.frame.height, 44, "Settings row height \(row.frame.height) < 44")
        }

        checkVisibleElementsNoZeroFrame(on: "Settings")
    }

    // MARK: - Tab Bar & Navigation (combined)

    func testTabBarNavigationAndSafeArea() {
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 3), "Tab bar should exist")
        let tabFrame = tabBar.frame

        let navBar = app.navigationBars.firstMatch
        XCTAssertTrue(navBar.waitForExistence(timeout: 3), "Navigation bar should exist")
        XCTAssertGreaterThanOrEqual(navBar.frame.origin.y, 44, "Nav bar overlaps status bar")

        let navBottom = navBar.frame.maxY
        XCTAssertGreaterThanOrEqual(navBottom, 47,
            "Nav bar bottom \(navBottom) overlaps status bar area")

        let tabTop = tabBar.frame.minY
        let screen = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(tabTop, screen.height - tabBar.frame.height - 34,
            "Tab bar overlaps home indicator area")

        let tabs: [(String, String, String)] = [
            ("tab.apps", "应用", "Apps"),
            ("tab.notifications", "通知", "Notifications"),
            ("tab.settings", "设置", "Settings")
        ]
        for (id, zh, en) in tabs {
            navigateToTab(identifier: id, zhName: zh, enName: en)
            for sv in app.scrollViews.allElementsBoundByIndex where sv.isHittable {
                XCTAssertLessThanOrEqual(sv.frame.maxY, tabFrame.minY + 1, "\(en): Scroll overlaps tab bar")
            }
            for cv in app.collectionViews.allElementsBoundByIndex where cv.isHittable {
                XCTAssertLessThanOrEqual(cv.frame.maxY, tabFrame.minY + 1, "\(en): Collection overlaps tab bar")
            }
        }

        let tabButtons = tabBar.buttons.allElementsBoundByIndex
        for btn in tabButtons where btn.exists {
            XCTAssertGreaterThan(btn.frame.width, 0, "Tab button has zero width")
            XCTAssertLessThanOrEqual(btn.frame.maxX, screen.width,
                "Tab button extends beyond screen width")
        }
    }

    // MARK: - Empty State

    func testEmptyStateActionVisibleAboveTabBar() {
        navigateToTab(identifier: "tab.apps", zhName: "应用", enName: "Apps")

        let wbkEmptyState = app.otherElements["wbk_empty_state"]
        let legacyEmptyState = app.otherElements["EmptyStateView"]
        let hasEmptyState = wbkEmptyState.waitForExistence(timeout: 3) || legacyEmptyState.waitForExistence(timeout: 3)

        if hasEmptyState {
            let resolvedEmptyState = wbkEmptyState.exists ? wbkEmptyState : legacyEmptyState
            let tabBar = app.tabBars.firstMatch
            XCTAssertTrue(tabBar.exists, "Tab bar should exist")
            for button in resolvedEmptyState.buttons.allElementsBoundByIndex where button.isHittable {
                XCTAssertLessThan(button.frame.maxY, tabBar.frame.minY, "Empty state button behind tab bar")
            }
        } else {
            let tabBar = app.tabBars.firstMatch
            XCTAssertTrue(tabBar.exists, "Tab bar should exist even when no empty state is shown")
            XCTAssertGreaterThan(app.staticTexts.count, 0, "Apps should have visible content when empty state is absent")
        }
    }

    // MARK: - Text & Frame Containment (lightweight)

    func testTextAndButtonsOnCurrentTab() {
        let screen = app.windows.element(boundBy: 0).frame

        let labels = app.staticTexts.allElementsBoundByIndex
        var labelChecked = 0
        for label in labels where label.exists {
            XCTAssertGreaterThan(label.frame.width, 0, "label '\(label.identifier)' has zero width")
            XCTAssertGreaterThan(label.frame.height, 0, "label '\(label.identifier)' has zero height")
            labelChecked += 1
            if labelChecked >= 30 { break }
        }

        let buttons = app.buttons.allElementsBoundByIndex
        var btnChecked = 0
        for element in buttons where element.isHittable {
            XCTAssertTrue(screen.contains(element.frame),
                "button '\(element.identifier)' frame \(element.frame) extends beyond screen \(screen)")
            btnChecked += 1
            if btnChecked >= 30 { break }
        }
    }
    // MARK: - iPhone SE Layout

    // Note: Run this test separately with SE destination:
    // xcodebuild test -destination 'platform=iOS Simulator,name=iPhone SE (3rd generation)'
    func testLayoutOnIPhoneSE() {
        let screen = app.windows.firstMatch.frame
        XCTAssertTrue(screen.width > 0, "Screen width should be positive")

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 3), "Tab bar should exist")

        let tabButtons = tabBar.buttons.allElementsBoundByIndex
        for btn in tabButtons where btn.exists {
            XCTAssertLessThanOrEqual(btn.frame.maxX, screen.width,
                "Tab button '\(btn.identifier)' extends beyond SE screen width \(screen.width)")
        }

        navigateToTab(identifier: "tab.apps", zhName: "应用", enName: "Apps")
        let searchField = app.otherElements["wbk_search_field"]
        if searchField.waitForExistence(timeout: 3) {
            XCTAssertLessThanOrEqual(searchField.frame.maxX, screen.width,
                "Search field extends beyond SE screen")
        }

        navigateToTab(identifier: "tab.notifications", zhName: "通知", enName: "Notifications")
        let pills = app.otherElements.matching(NSPredicate(format: "identifier BEGINSWITH 'filter_'")).allElementsBoundByIndex
        for pill in pills where pill.isHittable {
            XCTAssertLessThanOrEqual(pill.frame.maxX, screen.width,
                "Filter pill extends beyond SE screen")
        }

        let labels = app.staticTexts.allElementsBoundByIndex
        var labelChecked = 0
        for label in labels where label.exists && label.isHittable {
            XCTAssertLessThanOrEqual(label.frame.maxX, screen.width + 1,
                "Label '\(label.label.prefix(20))' extends beyond SE screen")
            labelChecked += 1
            if labelChecked >= 20 { break }
        }
    }
}

final class ComponentCatalogLayoutTests: XCTestCase {

    let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launchArguments = ["--ui-testing", "--show-component-catalog"]
        app.launch()
        _ = app.scrollViews["ComponentCatalogScrollView"].waitForExistence(timeout: 5)
    }

    func testLastItemInScrollViewCanBeScrolledIntoView() {
        let sv = app.scrollViews["ComponentCatalogScrollView"]
        XCTAssertTrue(sv.exists, "ComponentCatalogScrollView should exist")
        for _ in 0..<8 {
            sv.swipeUp()
        }
        let allOtherElements = sv.otherElements.allElementsBoundByIndex
        XCTAssertGreaterThan(allOtherElements.count, 0, "ComponentCatalog should have at least one element")
        let last = allOtherElements.last!
        XCTAssertTrue(last.waitForExistence(timeout: 3), "Last item should exist after scrolling")
        XCTAssertTrue(last.isHittable, "Last item not hittable after scrolling")
    }

    func testComponentCatalogAllButtonsAccessible() {
        let sv = app.scrollViews["ComponentCatalogScrollView"]
        XCTAssertTrue(sv.exists, "ComponentCatalogScrollView should exist")
        var checked = 0
        for button in app.buttons.allElementsBoundByIndex where button.isHittable {
            XCTAssertGreaterThan(button.frame.width, 0, "Button zero width")
            XCTAssertGreaterThan(button.frame.height, 0, "Button zero height")
            checked += 1
            if checked >= 30 { break }
        }
    }
}
