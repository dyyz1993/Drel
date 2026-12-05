import UIKit
import XCTest
@testable import Drel

final class ScreenshotAnnotationTests: XCTestCase {
    private func solidColor(_ size: CGSize, color: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    private func pixel(_ image: UIImage, x: Int, y: Int) -> [UInt8] {
        guard let cg = image.cgImage else { return [] }
        let width = cg.width, height = cg.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        let offset = (y * width + x) * 4
        return Array(data[offset..<offset + 3])
    }

    // MARK: - Transform

    func testFittingCentersAndKeepsAspectRatio() {
        let transform = ScreenshotAnnotationTransform.fitting(imageSize: CGSize(width: 200, height: 100), in: CGSize(width: 100, height: 100))
        XCTAssertEqual(transform.scale, 0.5, accuracy: 0.0001)
        XCTAssertEqual(transform.offset, CGPoint(x: 0, y: 25))
        XCTAssertEqual(transform.toScreen(CGPoint(x: 200, y: 100)), CGPoint(x: 100, y: 75))
        XCTAssertEqual(transform.toImage(CGPoint(x: 100, y: 75)), CGPoint(x: 200, y: 100))
    }

    func testFittingRejectsEmptySizes() {
        let transform = ScreenshotAnnotationTransform.fitting(imageSize: .zero, in: CGSize(width: 10, height: 10))
        XCTAssertEqual(transform, ScreenshotAnnotationTransform())
    }

    func testToImageInvertsToScreenAtAnyZoom() {
        let transform = ScreenshotAnnotationTransform(scale: 2.5, offset: CGPoint(x: -40, y: 13))
        let point = CGPoint(x: 17, y: 91)
        XCTAssertEqual(transform.toImage(transform.toScreen(point)), point)
    }

    // MARK: - Document

    func testUndoPopsMarksOneAtATime() {
        var document = ScreenshotAnnotationDocument()
        XCTAssertNil(document.undo())
        document.append(.rect(CGRect(x: 0, y: 0, width: 1, height: 1)))
        document.append(.text("这里", CGPoint(x: 5, y: 5)))
        XCTAssertEqual(document.count, 2)
        XCTAssertEqual(document.undo(), .text("这里", CGPoint(x: 5, y: 5)))
        XCTAssertEqual(document.undo(), .rect(CGRect(x: 0, y: 0, width: 1, height: 1)))
        XCTAssertTrue(document.isEmpty)
    }

    func testRemoveAllClearsTheStack() {
        var document = ScreenshotAnnotationDocument()
        document.append(.rect(CGRect(x: 0, y: 0, width: 3, height: 3)))
        document.removeAll()
        XCTAssertTrue(document.isEmpty)
        XCTAssertNil(document.undo())
    }

    func testRectBoundsAreStandardized() {
        let backwards = CGRect(x: 10, y: 20, width: -6, height: -4)
        XCTAssertEqual(ScreenshotAnnotation.rect(backwards).bounds, CGRect(x: 4, y: 16, width: 6, height: 4))
    }

    // MARK: - Rendering

    func testEmptyDocumentReturnsTheSameImageInstance() {
        let image = solidColor(CGSize(width: 40, height: 30), color: .blue)
        let rendered = ScreenshotAnnotationRenderer.render(image: image, document: ScreenshotAnnotationDocument())
        XCTAssertTrue(rendered === image, "no second bitmap may be allocated when there is nothing to draw")
    }

    func testRenderKeepsThePixelSizeAndColorsTheFrame() throws {
        let image = solidColor(CGSize(width: 100, height: 100), color: .white)
        var document = ScreenshotAnnotationDocument()
        document.append(.rect(CGRect(x: 10, y: 10, width: 80, height: 80)))
        let rendered = ScreenshotAnnotationRenderer.render(image: image, document: document)
        let cg = try XCTUnwrap(rendered.cgImage)
        XCTAssertEqual(cg.width, 100)
        XCTAssertEqual(cg.height, 100)
        // The 3pt stroke runs down the middle of the rect's left edge at x=10.
        let stroke = pixel(rendered, x: 10, y: 50)
        XCTAssertGreaterThan(Int(stroke[0]), 180, "left edge of the frame must be the error red")
        XCTAssertLessThan(Int(stroke[1]), 80)
        // Inside the frame the image is untouched.
        XCTAssertEqual(pixel(rendered, x: 50, y: 50), [255, 255, 255])
        XCTAssertEqual(pixel(rendered, x: 3, y: 50), [255, 255, 255])
    }

    func testRenderWithNoMarksIsPixelIdenticalToTheInput() {
        let image = solidColor(CGSize(width: 20, height: 20), color: .green)
        var document = ScreenshotAnnotationDocument()
        document.append(.rect(CGRect(x: 0, y: 0, width: 1, height: 1)))
        document.undo()
        let rendered = ScreenshotAnnotationRenderer.render(image: image, document: document)
        XCTAssertTrue(rendered === image)
    }

    func testTextMarkDrawsItsBackingAtTheAnchor() throws {
        let image = solidColor(CGSize(width: 120, height: 60), color: .black)
        var document = ScreenshotAnnotationDocument()
        document.append(.text("BUG", CGPoint(x: 10, y: 10)))
        let rendered = ScreenshotAnnotationRenderer.render(image: image, document: document)
        let cg = try XCTUnwrap(rendered.cgImage)
        XCTAssertEqual(cg.width, 120)
        let inside = pixel(rendered, x: 12, y: 12)
        XCTAssertGreaterThan(Int(inside[0]), 200, "the pale backing under the text replaces the black pixel")
    }
}
