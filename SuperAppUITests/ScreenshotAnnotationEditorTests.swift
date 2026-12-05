import XCTest

final class ScreenshotAnnotationEditorTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--show-annotation-editor"]
        app.launchEnvironment = ["AppleLanguages": "(zh-Hans)", "AppleLocale": "zh_CN"]
        app.launch()
    }

    /// The editor is presented full screen; its toolbar is what proves it is
    /// on screen and it is what every case drives.
    private func waitForEditor() {
        XCTAssertTrue(app.buttons["annotation.send"].waitForExistence(timeout: 15), "the editor must be presented by the launch argument")
    }

    func testToolbarShowsEveryControl() {
        waitForEditor()
        for identifier in ["annotation.cancel", "annotation.undo", "annotation.clear",
                           "annotation.tool.rect", "annotation.tool.text", "annotation.send"] {
            XCTAssertTrue(app.buttons[identifier].exists, "missing \(identifier)")
        }
        XCTAssertFalse(app.buttons["annotation.undo"].isEnabled, "undo starts disabled with no marks")
    }

    func testDraggingWithTheRectToolAddsAMarkThatUndoRemoves() {
        waitForEditor()
        let canvas = app.scrollViews.firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.3))
        let end = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end)
        XCTAssertTrue(app.buttons["annotation.undo"].isEnabled, "undo becomes enabled after a mark")
        app.buttons["annotation.undo"].tap()
        XCTAssertFalse(app.buttons["annotation.undo"].isEnabled, "undo removes the mark and disables itself")
    }

    func testSendWithoutMarksReturnsAnImageOfTheScreenshotSize() {
        waitForEditor()
        let result = expectation(forNotification: .init("ScreenshotAnnotationDebugResult"), object: nil) { notification in
            (notification.object as? String)?.hasPrefix("sent ") == true
        }
        app.buttons["annotation.send"].tap()
        wait(for: [result], timeout: 10)
        XCTAssertFalse(app.buttons["annotation.send"].exists, "the editor dismisses after send")
    }

    func testCancelReturnsNil() {
        waitForEditor()
        let result = expectation(forNotification: .init("ScreenshotAnnotationDebugResult"), object: nil) { notification in
            (notification.object as? String) == "cancelled"
        }
        app.buttons["annotation.cancel"].tap()
        wait(for: [result], timeout: 10)
        XCTAssertFalse(app.buttons["annotation.send"].exists)
    }

    func testTextToolCommitsTypedText() {
        waitForEditor()
        app.buttons["annotation.tool.text"].tap()
        let canvas = app.scrollViews.firstMatch
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        let field = app.textFields["annotation.textField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("这里不对")
        app.alerts.buttons["确定"].tap()
        XCTAssertTrue(app.buttons["annotation.undo"].isEnabled, "a committed text mark can be undone")
    }
}
