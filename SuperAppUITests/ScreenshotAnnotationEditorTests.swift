import XCTest

/// The screenshot annotation editor, driven through the launch argument
/// `--show-annotation-editor`: numbers with notes beside the top bar, the
/// glass dock, and the band around a zoomed picture.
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

    /// The editor is presented full screen; the dock's send slot is what
    /// proves it is on screen and it is what every case drives.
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
    /// The middle of an element, for dragging from it.
    private func centre(of element: XCUIElement) -> XCUICoordinate {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    }
    private var noteBadge: XCUIElement { app.staticTexts["annotation.note.badge"].firstMatch }
    private var noteField: XCUIElement { app.textFields["annotation.note.field"].firstMatch }
    private var toast: XCUIElement { app.descendants(matching: .any)["annotation.toast"].firstMatch }

    private func canvasPoint(_ dx: CGFloat, _ dy: CGFloat) -> XCUICoordinate {
        canvas.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: dy))
    }

    private func tool(_ name: String) -> XCUIElement { app.buttons["annotation.tool.\(name)"] }

    private func waitUntil(_ description: String, timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: timeout), .completed, description)
    }

    // MARK: - Dock

    func testDockShowsEveryToolAndNoClearButton() {
        waitForEditor()
        for identifier in ["annotation.cancel", "annotation.undo", "annotation.redo", "annotation.grip",
                           "annotation.tool.marker", "annotation.tool.brush", "annotation.tool.rect",
                           "annotation.tool.mosaic", "annotation.tool.text", "annotation.send"] {
            XCTAssertTrue(app.buttons[identifier].exists, "missing \(identifier)")
        }
        XCTAssertFalse(app.buttons["annotation.clear"].exists, "clear is gone: undo to the start covers it")
        XCTAssertFalse(app.buttons["annotation.ball"].exists, "the floating ball is gone")
        XCTAssertFalse(app.buttons["annotation.undo"].isEnabled, "undo starts disabled with no marks")
    }

    func testTheNumberToolIsSelectedByDefault() {
        waitForEditor()
        XCTAssertTrue(tool("marker").isSelected, "numbers are the default tool")
        XCTAssertEqual(tool("marker").value as? String, "1", "the slot shows the number the next tap places")
    }

    /// The grip folds the bar to a round handle and back.
    func testTheGripFoldsTheDockAndUnfoldsIt() {
        let grip = app.buttons["annotation.grip"]
        XCTAssertTrue(grip.waitForExistence(timeout: 5))
        let before = grip.frame
        grip.tap()
        waitUntil("the tools fold away") { !self.tool("mosaic").exists && !self.app.buttons["annotation.send"].exists }
        XCTAssertEqual(grip.frame.minX, before.minX, accuracy: 1, "folding keeps the handle at the left end")
        grip.tap()
        waitUntil("the tools come back") { self.tool("mosaic").exists && self.app.buttons["annotation.send"].exists }
        waitUntil("the handle returns to the left end of the bar") { abs(self.app.buttons["annotation.grip"].frame.minX - before.minX) < 1 }
    }

    /// Dragging the grip to the left edge parks the bar there as an
    /// icons-only column; dragging it back down returns it to the bottom.
    func testDraggingTheGripToTheLeftEdgeParksTheDockThere() {
        let grip = app.buttons["annotation.grip"]
        XCTAssertTrue(grip.waitForExistence(timeout: 5))
        XCTAssertTrue(canvas.exists)
        let wide = tool("marker").frame.width
        centre(of: grip).press(forDuration: 0.1, thenDragTo: canvasPoint(0.04, 0.5))
        waitUntil("the bar parks on the left") { self.tool("marker").frame.minX < 20 && self.tool("marker").frame.width < wide }
        XCTAssertTrue(grip.frame.midY > 100, "the parked column is centred vertically")
        centre(of: grip).press(forDuration: 0.1, thenDragTo: canvasPoint(0.6, 0.95))
        waitUntil("the bar returns to the bottom") { abs(self.tool("marker").frame.width - wide) < 1 && self.tool("marker").frame.maxY > 700 }
    }

    // MARK: - Numbers and notes

    /// Holding the mosaic button opens its glyph menu right above it.
    func testHoldingTheMosaicButtonOpensItsGlyphMenuAboveIt() {
        waitForEditor()
        let mosaic = tool("mosaic")
        XCTAssertTrue(mosaic.waitForExistence(timeout: 5))
        mosaic.press(forDuration: 0.8)
        let menu = app.otherElements["annotation.dockMenu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 3), "the glyph menu opens")
        XCTAssertEqual(menu.frame.midX, mosaic.frame.midX, accuracy: 4, "centred on the button it belongs to")
        XCTAssertLessThan(menu.frame.maxY, mosaic.frame.minY, "above the bar")
        canvasPoint(0.5, 0.3).tap()
        waitUntil("tapping elsewhere closes it") { !menu.exists }
    }

    func testTappingThePicturePlacesANumberAndOpensTheFocusedNoteField() {
        waitForEditor()
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        XCTAssertFalse(noteField.exists, "no note field before the first number")
        canvasPoint(0.5, 0.3).tap()
        XCTAssertTrue(noteBadge.waitForExistence(timeout: 5), "placing a number opens its note field")
        XCTAssertEqual(noteBadge.label, "编号 1")
        XCTAssertEqual(tool("marker").value as? String, "2", "the slot moves on to the next number")
        // Typing without tapping the field first: it already has the keyboard.
        noteField.typeText("焦点")
        waitUntil("the field took the keyboard at once") { (self.noteField.value as? String) == "焦点" }
        let cancelButton = app.buttons["annotation.cancel"]
        XCTAssertGreaterThanOrEqual(noteField.frame.minY, cancelButton.frame.maxY, "the field starts under the top bar")
        // The pill's own 5 pt padding plus the 4 pt gap, with a little slack
        // for how the automation rounds frames.
        XCTAssertLessThanOrEqual(noteField.frame.minY, cancelButton.frame.maxY + 20, "right under it, not further down")
        XCTAssertLessThan(noteField.frame.maxY, app.frame.height * 0.35, "at the top, never at the keyboard")
    }

    func testNotesFollowTheirNumberWhenTheUserSwitches() {
        waitForEditor()
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        canvasPoint(0.3, 0.25).tap()
        XCTAssertTrue(noteField.waitForExistence(timeout: 5))
        noteField.typeText("这里应该是王小明")
        canvasPoint(0.7, 0.25).tap()
        waitUntil("the field switches to the second number") { self.noteBadge.label == "编号 2" }
        let fresh = noteField.value as? String ?? "missing"
        XCTAssertTrue(fresh.isEmpty || fresh == "写一句说明（可不写）", "a fresh number starts with an empty note, got \(fresh)")
        canvasPoint(0.3, 0.25).tap()
        waitUntil("tapping the first number brings its note back") {
            self.noteBadge.label == "编号 1" && (self.noteField.value as? String) == "这里应该是王小明"
        }
        XCTAssertEqual(tool("marker").value as? String, "3", "picking a number places nothing new")
    }

    /// From the frame tool, a tap on a number goes back to editing it.
    func testTappingANumberWhileFramingGoesBackToTheNumberTool() {
        waitForEditor()
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        canvasPoint(0.4, 0.3).tap()
        XCTAssertTrue(noteBadge.waitForExistence(timeout: 5))
        tool("rect").tap()
        XCTAssertTrue(tool("rect").isSelected)
        waitUntil("leaving the numbers closes the note field") { !self.noteField.exists }
        canvasPoint(0.4, 0.3).tap()
        waitUntil("the number is picked and the tool follows") {
            self.tool("marker").isSelected && self.noteBadge.exists && self.noteBadge.label == "编号 1"
        }
        XCTAssertEqual(tool("marker").value as? String, "2", "nothing new was placed")
    }

    func testTheEleventhNumberIsRefused() {
        waitForEditor()
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        // Ten spots clear of each other and of the keyboard that comes up
        // with the first note field.
        let columns: [CGFloat] = [0.15, 0.35, 0.5, 0.65, 0.85]
        let spots = [CGFloat(0.4), CGFloat(0.47)].flatMap { y in columns.map { (x: $0, y: y) } }
        XCTAssertEqual(spots.count, 10)
        for spot in spots { canvasPoint(spot.x, spot.y).tap() }
        waitUntil("ten numbers are placed") { self.tool("marker").value as? String == "·" }
        XCTAssertEqual(noteBadge.label, "编号 10")
        canvasPoint(0.5, 0.25).tap()
        XCTAssertTrue(toast.waitForExistence(timeout: 3), "the limit is explained")
        XCTAssertEqual(toast.label, "最多 10 个编号")
        XCTAssertEqual(noteBadge.label, "编号 10", "no eleventh number: the tap only picked the first one")
    }

    func testDraggingANumberMovesIt() {
        waitForEditor()
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        canvasPoint(0.3, 0.25).tap()
        waitUntil("the first number is down") { self.noteBadge.label == "编号 1" }
        canvasPoint(0.3, 0.25).press(forDuration: 0.1, thenDragTo: canvasPoint(0.6, 0.3))
        waitUntil("the drag is committed") { self.app.buttons["annotation.undo"].isEnabled }
        // Where the number used to be there is nothing now: a tap there
        // places the next number. Where it went, a tap picks it up again.
        canvasPoint(0.3, 0.25).tap()
        waitUntil("the old spot is free") { self.noteBadge.label == "编号 2" }
        canvasPoint(0.6, 0.3).tap()
        waitUntil("the number now lives at the new spot") { self.noteBadge.label == "编号 1" }
    }

    // MARK: - Zoom and the band

    /// Zoomed in, the picture can be dragged so a band shows along its
    /// top-left; the band stays after the fingers lift, and a tap on it
    /// places nothing.
    func testABandDraggedInStaysAndTakesNoNumber() {
        waitForEditor()
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        canvas.pinch(withScale: 2.2, velocity: 1)
        canvasPoint(0.3, 0.3).press(forDuration: 0.05, thenDragTo: canvasPoint(0.85, 0.7))
        // The picture's top-left corner now sits 28 pt in from the left and
        // 128 pt down; a tap to the left of it lands on the band.
        canvasPoint(0.02, 0.12).tap()
        XCTAssertTrue(toast.waitForExistence(timeout: 3), "the band is explained")
        XCTAssertEqual(toast.label, "黑边上不能标，把图拖回来再点")
        XCTAssertFalse(noteBadge.exists, "黑边上不能标")
        XCTAssertFalse(app.buttons["annotation.undo"].isEnabled, "nothing was drawn")
    }

    // MARK: - Marks

    func testDraggingWithTheRectToolAddsAMarkThatUndoRemoves() {
        waitForEditor()
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        tool("rect").tap()
        XCTAssertTrue(tool("rect").isSelected)
        canvasPoint(0.3, 0.35).press(forDuration: 0.1, thenDragTo: canvasPoint(0.7, 0.55))
        XCTAssertTrue(app.buttons["annotation.undo"].isEnabled, "undo becomes enabled after a mark")
        app.buttons["annotation.undo"].tap()
        XCTAssertFalse(app.buttons["annotation.undo"].isEnabled, "undo removes the mark and disables itself")
    }

    func testPaintingWithTheMosaicBrushAddsAMarkThatUndoRemovesAndFlattens() {
        waitForEditor()
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        tool("mosaic").tap()
        XCTAssertTrue(tool("mosaic").isSelected, "the mosaic tool becomes the selected tool")
        canvasPoint(0.25, 0.3).press(forDuration: 0.1, thenDragTo: canvasPoint(0.75, 0.6))
        XCTAssertTrue(app.buttons["annotation.undo"].isEnabled, "undo becomes enabled after a painted band")
        app.buttons["annotation.undo"].tap()
        XCTAssertFalse(app.buttons["annotation.undo"].isEnabled, "undo removes the band and disables itself")
        // Paint again and send: the mosaic must flatten into the export, and
        // the editor must still dismiss.
        canvasPoint(0.25, 0.3).press(forDuration: 0.1, thenDragTo: canvasPoint(0.75, 0.6))
        XCTAssertTrue(app.buttons["annotation.undo"].isEnabled)
        app.buttons["annotation.send"].tap()
        let result = waitForResult(prefix: "sent ")
        XCTAssertTrue(result.contains("notes 0"), "no notes typed: \(result)")
        XCTAssertFalse(app.buttons["annotation.send"].exists, "the editor dismisses after sending a mosaic")
    }

    func testSendWithoutMarksReturnsAnImageOfTheScreenshotSize() {
        waitForEditor()
        app.buttons["annotation.send"].tap()
        let result = waitForResult(prefix: "sent ")
        XCTAssertTrue(result.contains("x"), "the result carries the image size: \(result)")
        XCTAssertTrue(result.hasSuffix("notes 0"), "nothing typed, nothing spoken: \(result)")
        XCTAssertFalse(app.buttons["annotation.send"].exists, "the editor dismisses after send")
    }

    /// Only the numbers with a written note are handed over.
    func testSendCarriesOnlyTheNumbersThatHaveANote() {
        waitForEditor()
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        canvasPoint(0.3, 0.25).tap()
        XCTAssertTrue(noteField.waitForExistence(timeout: 5))
        noteField.typeText("第一条")
        canvasPoint(0.7, 0.25).tap()
        waitUntil("the second number is being edited") { self.noteBadge.label == "编号 2" }
        app.buttons["annotation.note.done"].tap()
        app.buttons["annotation.send"].tap()
        let result = waitForResult(prefix: "sent ")
        XCTAssertTrue(result.hasSuffix("notes 1"), "the second number was left empty: \(result)")
    }

    func testCancelReturnsNil() {
        waitForEditor()
        app.buttons["annotation.cancel"].tap()
        XCTAssertEqual(waitForResult(prefix: "cancelled"), "cancelled")
        XCTAssertFalse(app.buttons["annotation.send"].exists)
    }

    func testTextToolCommitsTypedText() {
        waitForEditor()
        tool("text").tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        canvasPoint(0.5, 0.4).tap()
        let field = app.textViews["annotation.textField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("这里不对")
        app.buttons["annotation.textCommit"].tap()
        XCTAssertTrue(app.buttons["annotation.undo"].isEnabled, "a committed text mark can be undone")
    }
}
