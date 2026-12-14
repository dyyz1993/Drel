import XCTest

final class ScreenshotAnnotationEditorTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        // UIKit reads AppleLanguages/AppleLocale from launch arguments (UserDefaults),
        // not environment variables; hosted runners boot in en_US by default.
        app.launchArguments = [
            "--ui-testing", "--show-annotation-editor",
            "-AppleLanguages", "(zh-Hans)",
            "-AppleLocale", "zh_CN"
        ]
        app.launchEnvironment = ["AppleLanguages": "(zh-Hans)", "AppleLocale": "zh_CN"]
        app.launch()
    }

    /// The editor is presented full screen; its toolbar is what proves it is
    /// on screen and it is what every case drives.
    private func waitForEditor() {
        XCTAssertTrue(app.buttons["annotation.send"].waitForExistence(timeout: 15), "the editor must be presented by the launch argument")
    }

    /// The debug entry point shows the editor's result on screen, because a
    /// notification posted in the app process never reaches the test process.
    private func waitForResult(prefix: String) -> String {
        let label = app.staticTexts["annotation.debugResult"]
        XCTAssertTrue(label.waitForExistence(timeout: 10), "the editor must report its result on screen")
        XCTAssertTrue(label.label.hasPrefix(prefix), "expected a result starting with \(prefix), got \(label.label)")
        return label.label
    }

    /// The scroll view is the canvas; look it up by identifier regardless of
    /// which element type UI automation files it under.
    private var canvas: XCUIElement { app.descendants(matching: .any)["annotation.canvas"].firstMatch }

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
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), "the canvas must be on screen")
        let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.35))
        let end = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.55))
        start.press(forDuration: 0.1, thenDragTo: end)
        XCTAssertTrue(app.buttons["annotation.undo"].isEnabled, "undo becomes enabled after a mark")
        app.buttons["annotation.undo"].tap()
        XCTAssertFalse(app.buttons["annotation.undo"].isEnabled, "undo removes the mark and disables itself")
    }

    func testDraggingWithTheMosaicToolAddsAMarkThatUndoRemoves() {
        waitForEditor()
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), "the canvas must be on screen")
        app.buttons["annotation.tool.mosaic"].tap()
        XCTAssertTrue(app.buttons["annotation.tool.mosaic"].isSelected, "the mosaic tool becomes the selected tool")
        let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.3))
        let end = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.6))
        start.press(forDuration: 0.1, thenDragTo: end)
        XCTAssertTrue(app.buttons["annotation.undo"].isEnabled, "undo becomes enabled after a mosaic mark")
        app.buttons["annotation.undo"].tap()
        XCTAssertFalse(app.buttons["annotation.undo"].isEnabled, "undo removes the mosaic mark and disables itself")
        // Draw again and send: the mosaic must flatten into the export, and
        // the editor must still dismiss.
        start.press(forDuration: 0.1, thenDragTo: end)
        XCTAssertTrue(app.buttons["annotation.undo"].isEnabled)
        app.buttons["annotation.send"].tap()
        let result = waitForResult(prefix: "sent ")
        XCTAssertTrue(result.contains("x"), "the result carries the image size: \(result)")
        XCTAssertFalse(app.buttons["annotation.send"].exists, "the editor dismisses after sending a mosaic")
    }

    func testSendWithoutMarksReturnsAnImageOfTheScreenshotSize() {
        waitForEditor()
        app.buttons["annotation.send"].tap()
        let result = waitForResult(prefix: "sent ")
        XCTAssertTrue(result.contains("x"), "the result carries the image size: \(result)")
        XCTAssertFalse(app.buttons["annotation.send"].exists, "the editor dismisses after send")
    }

    /// The floating unit is a ball plus one row of tools; a tap on the ball
    /// folds the row away and brings it back, with the ball staying put.
    func testBallFoldsTheToolRowAwayAndBack() {
        let ball = app.buttons["annotation.ball"]
        XCTAssertTrue(ball.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["annotation.tool.mosaic"].exists, "the row starts unfolded")
        let before = ball.frame
        ball.tap()
        XCTAssertFalse(app.buttons["annotation.tool.mosaic"].exists, "one tap folds the tools into the ball")
        XCTAssertEqual(ball.frame.minX, before.minX, accuracy: 1, "folding keeps the ball where it was")
        ball.tap()
        XCTAssertTrue(app.buttons["annotation.tool.mosaic"].waitForExistence(timeout: 5), "a second tap brings the row back")
    }

    /// The text tool is labelled with the word, not a glyph.
    func testTextToolIsLabelledWithTheWord() {
        let text = app.buttons["annotation.tool.text"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        XCTAssertEqual(text.label, "文字")
    }

    func testCancelReturnsNil() {
        waitForEditor()
        app.buttons["annotation.cancel"].tap()
        XCTAssertEqual(waitForResult(prefix: "cancelled"), "cancelled")
        XCTAssertFalse(app.buttons["annotation.send"].exists)
    }

    func testTextToolCommitsTypedText() {
        waitForEditor()
        app.buttons["annotation.tool.text"].tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        let field = app.textViews["annotation.textField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("这里不对")
        app.buttons["annotation.textCommit"].tap()
        XCTAssertTrue(app.buttons["annotation.undo"].isEnabled, "a committed text mark can be undone")
    }
}
