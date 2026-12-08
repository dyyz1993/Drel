import UIKit
import XCTest
import WebBridgeKit
@testable import Drel

/// The numbered-marker half of the annotation editor (build 186): numbers
/// that never refill, notes that travel with their number, a brush that
/// paints mosaic, and the taps that must and must not place anything.
final class ScreenshotAnnotationNotesTests: XCTestCase {
    private func solidColor(_ size: CGSize, color: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    /// A 2 pt black/white checkerboard: pure detail a mosaic has to erase.
    private func checkerboard(_ size: CGSize, cell: CGFloat = 2) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setFill()
            var y: CGFloat = 0, row = 0
            while y < size.height {
                var x: CGFloat = (row % 2 == 1) ? cell : 0
                while x < size.width {
                    context.fill(CGRect(x: x, y: y, width: cell, height: cell))
                    x += cell * 2
                }
                y += cell
                row += 1
            }
        }
    }

    /// The whole bitmap as RGBA rows, top row first.
    private func rgba(_ image: UIImage) -> [UInt8] {
        guard let cg = image.cgImage else { return [] }
        var data = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        let context = CGContext(data: &data, width: cg.width, height: cg.height, bitsPerComponent: 8,
                                bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        return data
    }

    private func pixel(_ image: UIImage, x: Int, y: Int) -> [UInt8] {
        guard let cg = image.cgImage else { return [] }
        let data = rgba(image)
        let offset = (y * cg.width + x) * 4
        return Array(data[offset..<offset + 3])
    }

    private func isPureBlackOrWhite(_ p: [UInt8]) -> Bool {
        (p[0] < 8 && p[1] < 8 && p[2] < 8) || (p[0] > 247 && p[1] > 247 && p[2] > 247)
    }

    private var markerRed: [UInt8] { [255, 69, 58] }

    // MARK: - Numbers

    func testMarkersAreNumberedInSequenceAndStopAtTen() {
        var document = ScreenshotAnnotationDocument()
        for expected in 1...10 {
            XCTAssertEqual(document.placeMarker(at: CGPoint(x: expected, y: expected)), expected)
        }
        XCTAssertFalse(document.canPlaceMarker)
        XCTAssertNil(document.placeMarker(at: CGPoint(x: 99, y: 99)), "an eleventh number is refused")
        XCTAssertEqual(document.markers.count, 10)
        XCTAssertEqual(document.nextMarkerIndex, 11)
    }

    func testRemovingAMarkerDoesNotRefillItsNumberAndUndoBringsItsNoteBack() {
        var document = ScreenshotAnnotationDocument()
        document.placeMarker(at: CGPoint(x: 1, y: 1))
        document.placeMarker(at: CGPoint(x: 2, y: 2))
        document.placeMarker(at: CGPoint(x: 3, y: 3))
        document.setNote("运费多算了", for: 2)
        XCTAssertTrue(document.removeMarker(2))
        XCTAssertEqual(document.note(for: 2), "", "the note goes with its number")
        XCTAssertEqual(document.placeMarker(at: CGPoint(x: 4, y: 4)), 4, "② is gone, the next is still ④")
        XCTAssertEqual(document.markers.compactMap(\.markerIndex), [1, 3, 4])

        // The last step was placing ④; one more undo takes back the removal.
        document.undo()
        XCTAssertEqual(document.markers.compactMap(\.markerIndex), [1, 3])
        document.undo()
        XCTAssertEqual(document.markers.compactMap(\.markerIndex), [1, 2, 3])
        XCTAssertEqual(document.note(for: 2), "运费多算了", "and the note it had comes back with it")
    }

    func testMarkerBoundsAreTheCircleAroundItsCentre() {
        XCTAssertEqual(ScreenshotAnnotation.marker(3, CGPoint(x: 10, y: 20)).bounds,
                       CGRect(x: -5, y: 5, width: 30, height: 30))
        XCTAssertEqual(ScreenshotAnnotation.marker(3, CGPoint(x: 10, y: 20)).markerIndex, 3)
        XCTAssertNil(ScreenshotAnnotation.rect(.zero).markerIndex)
    }

    func testAMarkerTakesItsNoteWithItWhenUndone() {
        var document = ScreenshotAnnotationDocument()
        document.placeMarker(at: CGPoint(x: 5, y: 5))
        document.setNote("这里应该是「王小明」", for: 1)
        XCTAssertEqual(document.spokenNotes.map(\.text), ["这里应该是「王小明」"])
        document.undo()
        XCTAssertTrue(document.spokenNotes.isEmpty, "undoing the marker undoes its note")
        document.redo()
        XCTAssertEqual(document.spokenNotes.map(\.text), ["这里应该是「王小明」"], "redo brings the note back")
    }

    func testTypingANoteIsNotAnUndoStepOfItsOwn() {
        var document = ScreenshotAnnotationDocument()
        document.placeMarker(at: CGPoint(x: 5, y: 5))
        document.setNote("a", for: 1)
        document.setNote("ab", for: 1)
        document.setNote("abc", for: 1)
        document.undo()
        XCTAssertFalse(document.canUndo, "three keystrokes later there is still one step to undo, not four")
    }

    func testOnlyWrittenNotesAreSpokenTrimmedAndInNumberOrder() {
        var document = ScreenshotAnnotationDocument()
        for x in [3, 1, 2] { document.placeMarker(at: CGPoint(x: CGFloat(x), y: 10)) }
        document.setNote("  第三条  ", for: 3)
        document.setNote("   ", for: 2)
        document.setNote("第一条", for: 1)
        let spoken = document.spokenNotes
        XCTAssertEqual(spoken.map(\.index), [1, 3])
        XCTAssertEqual(spoken.map(\.text), ["第一条", "第三条"])
        // Numbers follow placement order: ① sat down at x = 3, ③ at x = 2.
        XCTAssertEqual(spoken.map(\.centre), [CGPoint(x: 3, y: 10), CGPoint(x: 2, y: 10)])
    }

    func testCaptureNotesCarryWhereEachNumberSits() {
        var document = ScreenshotAnnotationDocument()
        document.placeMarker(at: CGPoint(x: 100, y: 50))
        document.setNote("看这里", for: 1)
        let notes = document.captureNotes(imageSize: CGSize(width: 400, height: 200))
        XCTAssertEqual(notes.count, 1)
        XCTAssertEqual(notes.first?.index, 1)
        XCTAssertEqual(notes.first?.text, "看这里")
        XCTAssertEqual(notes.first?.x ?? 0, 0.25, accuracy: 0.0001)
        XCTAssertEqual(notes.first?.y ?? 0, 0.25, accuracy: 0.0001)
    }

    func testMovingAMarkerIsOneUndoStep() {
        var document = ScreenshotAnnotationDocument()
        document.placeMarker(at: CGPoint(x: 10, y: 10))
        document.setNote("moved", for: 1)
        XCTAssertTrue(document.moveMarker(1, to: CGPoint(x: 40, y: 60)))
        XCTAssertEqual(document.markerCentre(of: 1), CGPoint(x: 40, y: 60))
        XCTAssertEqual(document.spokenNotes.first?.centre, CGPoint(x: 40, y: 60), "the note follows its number")
        XCTAssertFalse(document.moveMarker(7, to: .zero), "moving a number that is not there does nothing")
        document.undo()
        XCTAssertEqual(document.markerCentre(of: 1), CGPoint(x: 10, y: 10))
        XCTAssertEqual(document.note(for: 1), "moved", "a move never touches the note")
        document.redo()
        XCTAssertEqual(document.markerCentre(of: 1), CGPoint(x: 40, y: 60))
    }

    func testHistoryKeepsTheLastEightySteps() {
        var document = ScreenshotAnnotationDocument()
        for index in 0...80 { document.append(.rect(CGRect(x: CGFloat(index), y: 0, width: 1, height: 1))) }
        var undone = 0
        while document.canUndo { document.undo(); undone += 1 }
        XCTAssertEqual(undone, 80, "the oldest step fell off")
        XCTAssertEqual(document.count, 1, "the first mark stays")
    }

    // MARK: - Export

    func testRenderDrawsTheMarkerAsARedCircleWithAWhiteNumber() throws {
        let image = solidColor(CGSize(width: 100, height: 100), color: .white)
        var document = ScreenshotAnnotationDocument()
        document.placeMarker(at: CGPoint(x: 50, y: 50))
        document.setNote("不画在图上", for: 1)
        let rendered = try XCTUnwrap(ScreenshotAnnotationRenderer.render(image: image, document: document).cgImage)
        XCTAssertEqual(rendered.width, 100)
        XCTAssertEqual(rendered.height, 100, "a note never grows the picture")
        // The ring of the circle, clear of the digit: 14 pt from the centre.
        XCTAssertEqual(pixel(UIImage(cgImage: rendered), x: 50, y: 36), markerRed)
        XCTAssertEqual(pixel(UIImage(cgImage: rendered), x: 36, y: 50), markerRed)
        // White somewhere inside: the number.
        var white = 0
        for x in 42..<58 { for y in 42..<58 where pixel(UIImage(cgImage: rendered), x: x, y: y) == [255, 255, 255] { white += 1 } }
        XCTAssertGreaterThan(white, 12, "the number is drawn in white")
        // Outside the marker the picture is untouched.
        XCTAssertEqual(pixel(UIImage(cgImage: rendered), x: 50, y: 20), [255, 255, 255])
    }

    func testMarkersAreDrawnOverEarlierMarks() {
        let image = solidColor(CGSize(width: 60, height: 60), color: .white)
        var document = ScreenshotAnnotationDocument()
        document.append(.rect(CGRect(x: 5, y: 5, width: 50, height: 50)))
        document.placeMarker(at: CGPoint(x: 30, y: 30))
        document.append(.brush([CGPoint(x: 0, y: 0), CGPoint(x: 60, y: 60)], 9))
        let rendered = ScreenshotAnnotationRenderer.render(image: image, document: document)
        // On the brush stroke (the diagonal through the centre), inside the
        // circle, clear of the digit: the circle is on top of the stroke.
        XCTAssertEqual(pixel(rendered, x: 37, y: 37), markerRed)
    }

    // MARK: - Brush mosaic

    func testBrushBlockSideIsTwelvePointsAndNeverBelowSix() {
        XCTAssertEqual(ScreenshotAnnotationMosaic.brushBlockSide(forImageSize: CGSize(width: 1179, height: 2556)), 12)
        XCTAssertEqual(ScreenshotAnnotationMosaic.brushBlockSide(forImageSize: CGSize(width: 100, height: 100)), 6)
        XCTAssertEqual(ScreenshotAnnotationMosaic.brushBlockSide(forImageSize: .zero), 8)
    }

    func testDensifyPutsACircleEverySixPoints() {
        let dense = ScreenshotAnnotationMosaic.densify([CGPoint(x: 0, y: 0), CGPoint(x: 30, y: 0)])
        XCTAssertEqual(dense.count, 6)
        XCTAssertEqual(dense.last, CGPoint(x: 30, y: 0))
        XCTAssertEqual(ScreenshotAnnotationMosaic.densify([CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 0)]).count, 2)
        XCTAssertTrue(ScreenshotAnnotationMosaic.densify([]).isEmpty)
    }

    func testBrushMosaicErasesOnlyThePaintedBand() throws {
        let image = checkerboard(CGSize(width: 80, height: 80))
        var document = ScreenshotAnnotationDocument()
        document.append(.mosaicBrush(ScreenshotAnnotationMosaic.densify([CGPoint(x: 10, y: 40), CGPoint(x: 70, y: 40)])))
        let rendered = ScreenshotAnnotationRenderer.render(image: image, document: document)
        // On the band: no pure black or white survives.
        for x in stride(from: 10, through: 70, by: 4) {
            XCTAssertFalse(isPureBlackOrWhite(pixel(rendered, x: x, y: 40)), "(\(x), 40) is painted, it must be mosaic")
        }
        // Well off the band: untouched.
        for x in stride(from: 12, through: 68, by: 8) {
            let before = pixel(image, x: x, y: 6), after = pixel(rendered, x: x, y: 6)
            XCTAssertEqual(before, after, "(\(x), 6) is 34 pt off the band's centre line")
        }
        XCTAssertEqual(pixel(rendered, x: 4, y: 4), pixel(image, x: 4, y: 4))
        XCTAssertEqual(pixel(rendered, x: 4, y: 76), pixel(image, x: 4, y: 76))
    }

    func testBrushMosaicBoundsGrowByTheBrushRadius() {
        let mark = ScreenshotAnnotation.mosaicBrush([CGPoint(x: 10, y: 10), CGPoint(x: 30, y: 50)])
        XCTAssertEqual(mark.bounds, CGRect(x: 10 - 26, y: 10 - 26, width: 20 + 52, height: 40 + 52))
    }

    func testBrushMosaicIsUndoneAndRedoneLikeAnyMark() {
        var document = ScreenshotAnnotationDocument()
        document.append(.mosaicBrush([CGPoint(x: 1, y: 1)]))
        XCTAssertEqual(document.undo(), .mosaicBrush([CGPoint(x: 1, y: 1)]))
        XCTAssertTrue(document.isEmpty)
        XCTAssertEqual(document.redo(), .mosaicBrush([CGPoint(x: 1, y: 1)]))
    }

    // MARK: - Canvas

    @MainActor
    private func laidOutCanvas(image: UIImage, size: CGSize) -> (ScreenshotAnnotationCanvasView, UIWindow) {
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        let canvas = ScreenshotAnnotationCanvasView(image: image)
        canvas.frame = window.bounds
        window.addSubview(canvas)
        window.makeKeyAndVisible()
        canvas.layoutIfNeeded()
        return (canvas, window)
    }

    @MainActor
    func testTheNumberToolIsTheDefaultAndTheTapPlacesTheNextNumber() {
        let (canvas, window) = laidOutCanvas(image: solidColor(CGSize(width: 200, height: 200), color: .white), size: CGSize(width: 200, height: 200))
        defer { window.isHidden = true }
        XCTAssertEqual(canvas.tool, .marker)
        var placed: [Int] = []
        canvas.onMarkerPlaced = { placed.append($0) }
        canvas.tap(atCanvas: CGPoint(x: 40, y: 40))
        canvas.tap(atCanvas: CGPoint(x: 120, y: 60))
        XCTAssertEqual(placed, [1, 2])
        XCTAssertEqual(canvas.document.markers.compactMap(\.markerIndex), [1, 2])
        XCTAssertEqual(canvas.selectedMarkerIndex, 2, "the number just placed is the one being edited")
        XCTAssertEqual(canvas.document.markerCentre(of: 1), CGPoint(x: 40, y: 40), "zoom 1 on a screen-sized picture: points are image points")
    }

    @MainActor
    func testATapOnTheBlackBandPlacesNothingAndSaysWhy() {
        // A wide picture in a square canvas: the band is above and below it.
        let (canvas, window) = laidOutCanvas(image: solidColor(CGSize(width: 200, height: 100), color: .white), size: CGSize(width: 200, height: 200))
        defer { window.isHidden = true }
        var hints = 0
        canvas.onInvalidTap = { hints += 1 }
        canvas.tap(atCanvas: CGPoint(x: 100, y: 20))
        canvas.tap(atCanvas: CGPoint(x: 100, y: 180))
        XCTAssertEqual(hints, 2)
        XCTAssertTrue(canvas.document.markers.isEmpty, "黑边上不能标")
        canvas.tap(atCanvas: CGPoint(x: 100, y: 100))
        XCTAssertEqual(canvas.document.markers.count, 1, "the picture itself takes the number")
    }

    @MainActor
    func testPickingAMarkerSwitchesBackToTheNumberTool() {
        let (canvas, window) = laidOutCanvas(image: solidColor(CGSize(width: 200, height: 200), color: .white), size: CGSize(width: 200, height: 200))
        defer { window.isHidden = true }
        canvas.placeMarker(atImage: CGPoint(x: 60, y: 60))
        canvas.deselectMarker()
        canvas.tool = .rect
        var switched: ScreenshotAnnotationCanvasView.Tool?
        canvas.onToolChanged = { switched = $0 }
        var selected: Int?
        canvas.onMarkerSelected = { selected = $0 }
        // From the frame tool, a tap on the number goes back to editing it.
        canvas.tap(atCanvas: CGPoint(x: 66, y: 58))
        XCTAssertEqual(canvas.tool, .marker)
        XCTAssertEqual(switched, .marker)
        XCTAssertEqual(selected, 1)
        XCTAssertEqual(canvas.selectedMarkerIndex, 1)
        XCTAssertEqual(canvas.document.markers.count, 1, "nothing new was placed")
        // A tap 40 pt away from the number does not pick it.
        XCTAssertNil(canvas.markerIndex(at: CGPoint(x: 106, y: 60)))
        XCTAssertEqual(canvas.markerIndex(at: CGPoint(x: 75, y: 60)), 1, "within 22 pt of the centre it hits")
    }

    @MainActor
    func testUndoingTheMarkerClosesItsNote() {
        let (canvas, window) = laidOutCanvas(image: solidColor(CGSize(width: 200, height: 200), color: .white), size: CGSize(width: 200, height: 200))
        defer { window.isHidden = true }
        var deselected = 0
        canvas.onMarkerDeselected = { deselected += 1 }
        canvas.placeMarker(atImage: CGPoint(x: 60, y: 60))
        canvas.setNote("draft", for: 1)
        canvas.undo()
        XCTAssertNil(canvas.selectedMarkerIndex)
        XCTAssertEqual(deselected, 1)
        XCTAssertTrue(canvas.document.spokenNotes.isEmpty)
    }

    @MainActor
    func testTheEleventhTapIsRefused() {
        let (canvas, window) = laidOutCanvas(image: solidColor(CGSize(width: 200, height: 200), color: .white), size: CGSize(width: 200, height: 200))
        defer { window.isHidden = true }
        var refusals = 0
        canvas.onMarkerLimitReached = { refusals += 1 }
        for index in 0..<10 { canvas.placeMarker(atImage: CGPoint(x: CGFloat(10 + index * 15), y: 100)) }
        XCTAssertNil(canvas.placeMarker(atImage: CGPoint(x: 100, y: 180)))
        XCTAssertEqual(refusals, 1)
        XCTAssertEqual(canvas.document.markers.count, 10)
    }

    /// The selected number wears the gold ring on screen; the others keep
    /// the faint red one. Read off the real canvas, rendered.
    @MainActor
    func testTheSelectedMarkerWearsAGoldRingWhileEditing() throws {
        let (canvas, window) = laidOutCanvas(image: solidColor(CGSize(width: 200, height: 200), color: .white), size: CGSize(width: 200, height: 200))
        defer { window.isHidden = true }
        canvas.placeMarker(atImage: CGPoint(x: 60, y: 100))
        canvas.placeMarker(atImage: CGPoint(x: 140, y: 100))
        canvas.selectMarker(1)
        XCTAssertEqual(canvas.selectedMarkerIndex, 1)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let rendered = UIGraphicsImageRenderer(size: canvas.bounds.size, format: format).image { _ in
            canvas.drawHierarchy(in: canvas.bounds, afterScreenUpdates: true)
        }
        // 16 pt right of each centre: inside the 15…18 pt ring.
        let selectedRing = pixel(rendered, x: 76, y: 100)
        XCTAssertGreaterThan(Int(selectedRing[0]), 230, "gold: \(selectedRing)")
        XCTAssertGreaterThan(Int(selectedRing[1]), 180, "gold: \(selectedRing)")
        XCTAssertLessThan(Int(selectedRing[2]), 80, "gold: \(selectedRing)")
        let plainRing = pixel(rendered, x: 156, y: 100)
        XCTAssertFalse(plainRing[1] < 120, "the other number keeps its faint red ring, not gold: \(plainRing)")
    }

    /// The band the user dragged in stays put when the zoom gesture ends.
    @MainActor
    func testABandDraggedInStaysAfterTheZoomEnds() {
        let (canvas, window) = laidOutCanvas(image: solidColor(CGSize(width: 200, height: 200), color: .white), size: CGSize(width: 200, height: 200))
        defer { window.isHidden = true }
        canvas.drawingMargins = UIEdgeInsets(top: 128, left: 28, bottom: 116, right: 28)
        canvas.scrollView.setZoomScale(2, animated: false)
        canvas.layoutIfNeeded()
        // The band exists because the zoomed picture may be dragged into the
        // margins on every side.
        XCTAssertEqual(canvas.scrollView.contentInset, UIEdgeInsets(top: 128, left: 28, bottom: 116, right: 28))
        // Drag the picture fully to the top-left: a band of the right and
        // bottom margins shows.
        let offset = CGPoint(x: -28, y: -128)
        canvas.scrollView.setContentOffset(offset, animated: false)
        // What the zoom gesture ends with: the insets are refreshed, the
        // offset is left where the user dragged it.
        canvas.scrollViewDidZoom(canvas.scrollView)
        XCTAssertEqual(canvas.scrollView.contentOffset, offset)
        XCTAssertEqual(canvas.scrollView.contentInset, UIEdgeInsets(top: 128, left: 28, bottom: 116, right: 28))
        // The scroll view places its content at -offset: the picture's
        // top-left corner now shows 28 pt in from the left and 128 pt down.
        let corner = CGPoint(x: -canvas.scrollView.contentOffset.x, y: -canvas.scrollView.contentOffset.y)
        XCTAssertEqual(corner.x, 28, accuracy: 0.5, "a 28 pt band on the left")
        XCTAssertEqual(corner.y, 128, accuracy: 0.5, "a 128 pt band at the top")
    }

    /// A mark lands where the finger was, band or no band. The scroll view
    /// puts its content at `-contentOffset`; the inset only widens the range
    /// the offset may take, so subtracting it again put every mark one
    /// inset up and to the left of the finger once a band was showing.
    @MainActor
    func testAMarkLandsWhereTheFingerWasWithABandShowing() {
        let (canvas, window) = laidOutCanvas(image: solidColor(CGSize(width: 200, height: 200), color: .white), size: CGSize(width: 200, height: 200))
        defer { window.isHidden = true }
        canvas.drawingMargins = UIEdgeInsets(top: 128, left: 28, bottom: 116, right: 28)
        canvas.scrollView.setZoomScale(2, animated: false)
        canvas.layoutIfNeeded()
        canvas.scrollView.setContentOffset(CGPoint(x: -28, y: -128), animated: false)
        canvas.layoutIfNeeded()
        XCTAssertEqual(canvas.scrollView.contentInset, UIEdgeInsets(top: 128, left: 28, bottom: 116, right: 28))

        XCTAssertEqual(canvas.toImage(CGPoint(x: 28, y: 128)), CGPoint(x: 0, y: 0), "the picture's top-left corner is where the band ends")
        XCTAssertEqual(canvas.toImage(CGPoint(x: 228, y: 328)), CGPoint(x: 100, y: 100), "200 screen points in at zoom 2 is 100 image points")
        XCTAssertEqual(canvas.toImage(CGPoint(x: 428, y: 528)), CGPoint(x: 200, y: 200), "the bottom-right corner of the picture")
        // Where a tap lands: on the band it is off the picture, one point
        // in from the corner it is on it.
        XCTAssertFalse(canvas.isOnPicture(CGPoint(x: 27, y: 200)))
        XCTAssertTrue(canvas.isOnPicture(CGPoint(x: 28, y: 200)))
        XCTAssertFalse(canvas.isOnPicture(CGPoint(x: 200, y: 127)))
        XCTAssertTrue(canvas.isOnPicture(CGPoint(x: 200, y: 128)))
    }
}
