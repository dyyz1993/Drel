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

    /// Reads one pixel (scale 1 bitmaps in these fixtures) as a UIColor.
    private func pixelColor(of image: UIImage, at point: CGPoint) -> UIColor {
        guard let cgImage = image.cgImage else { return .clear }
        let x = Int(point.x), y = Int(point.y)
        guard x >= 0, y >= 0, x < cgImage.width, y < cgImage.height else { return .clear }
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(UIColor.black.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        // CoreGraphics is bottom-up; the caller counts y from the top. The
        // draw origin puts the wanted pixel on the context's (0, 0) corner.
        context.draw(cgImage, in: CGRect(x: -CGFloat(x), y: CGFloat(y + 1 - cgImage.height),
                                         width: CGFloat(cgImage.width), height: CGFloat(cgImage.height)))
        return UIColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255,
                       blue: CGFloat(pixel[2]) / 255, alpha: CGFloat(pixel[3]) / 255)
    }

    /// True when the pixel is (near) pure white: these fixtures annotate on
    /// white backgrounds, so unannotated pixels stay white.
    private func isWhite(_ color: UIColor) -> Bool {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return red > 0.95 && green > 0.95 && blue > 0.95 && alpha > 0.95
    }

    /// A 2 pt black/white checkerboard: the finest detail a screenshot can
    /// carry, and exactly what a mosaic has to erase.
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

    /// Where exactly-black or exactly-white pixels remain in the rect.
    private func purePixelLocations(_ image: UIImage, in rect: CGRect) -> [String] {
        guard let cg = image.cgImage else { return [] }
        let width = cg.width, height = cg.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        var out: [String] = []
        // Half-open: pixel `maxX` is the first one outside the mark.
        let minX = max(0, Int(rect.minX)), maxX = min(width - 1, Int(rect.maxX) - 1)
        let minY = max(0, Int(rect.minY)), maxY = min(height - 1, Int(rect.maxY) - 1)
        guard minX <= maxX, minY <= maxY else { return [] }
        for y in minY...maxY { for x in minX...maxX {
            let i = (y * width + x) * 4
            let r = data[i], g = data[i + 1], b = data[i + 2]
            if (r < 8 && g < 8 && b < 8) || (r > 247 && g > 247 && b > 247) { out.append("\(x),\(y)=\(r),\(g),\(b)") }
        } }
        return out
    }

    /// Whether any pixel in the rect is still exactly black or exactly white:
    /// the two tones the checkerboard source is made of.
    private func containsPureBlackOrWhite(_ image: UIImage, in rect: CGRect) -> Bool {
        guard let cg = image.cgImage else { return false }
        let width = cg.width, height = cg.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        let minX = max(0, Int(rect.minX)), maxX = min(width - 1, Int(rect.maxX))
        let minY = max(0, Int(rect.minY)), maxY = min(height - 1, Int(rect.maxY))
        for y in minY...maxY { for x in minX...maxX {
            let i = (y * width + x) * 4
            let r = data[i], g = data[i + 1], b = data[i + 2]
            if (r < 8 && g < 8 && b < 8) || (r > 247 && g > 247 && b > 247) { return true }
        } }
        return false
    }

    /// Number of distinct RGB values in a rect: a checkerboard has 2, a
    /// pixelated region has few, a fully averaged one has 1.
    private func distinctColors(_ image: UIImage, in rect: CGRect) -> Int {
        guard let cg = image.cgImage else { return 0 }
        let width = cg.width, height = cg.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        var seen = Set<[UInt8]>()
        let minX = max(0, Int(rect.minX)), maxX = min(width - 1, Int(rect.maxX))
        let minY = max(0, Int(rect.minY)), maxY = min(height - 1, Int(rect.maxY))
        guard minX <= maxX, minY <= maxY else { return 0 }
        for y in minY...maxY {
            for x in minX...maxX {
                let offset = (y * width + x) * 4
                seen.insert([data[offset], data[offset + 1], data[offset + 2]])
            }
        }
        return seen.count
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

    /// Pixel assertions resolve the dynamic mark colours at draw time, so
    /// they pin the appearance: the error red is lighter in dark mode and a
    /// dark simulator turned these thresholds red.
    private func withLightAppearance(_ body: () throws -> Void) rethrows {
        let previous = UITraitCollection.current
        UITraitCollection.current = UITraitCollection(userInterfaceStyle: .light)
        defer { UITraitCollection.current = previous }
        try body()
    }

    func testRenderKeepsThePixelSizeAndColorsTheFrame() throws {
        try withLightAppearance {
        let image = solidColor(CGSize(width: 100, height: 100), color: .white)
        var document = ScreenshotAnnotationDocument()
        document.append(.rect(CGRect(x: 10, y: 10, width: 80, height: 80)))
        let rendered = ScreenshotAnnotationRenderer.render(image: image, document: document)
        let cg = try XCTUnwrap(rendered.cgImage)
        XCTAssertEqual(cg.width, 100)
        XCTAssertEqual(cg.height, 100)
        // The 3pt stroke runs down the middle of the rect's left edge at x=10.
        // The error token is lighter in dark mode, so the test reads
        // "red" as R − G, not an absolute green level (a dark simulator
        // made this fail with G = 113).
        let stroke = pixel(rendered, x: 10, y: 50)
        XCTAssertGreaterThan(Int(stroke[0]), 180, "left edge of the frame must be the error red")
        XCTAssertGreaterThan(Int(stroke[0]) - Int(stroke[1]), 60)
        // Inside the frame the image is untouched.
        XCTAssertEqual(pixel(rendered, x: 50, y: 50), [255, 255, 255])
        XCTAssertEqual(pixel(rendered, x: 3, y: 50), [255, 255, 255])
        }
    }

    func testRenderWithNoMarksIsPixelIdenticalToTheInput() {
        let image = solidColor(CGSize(width: 20, height: 20), color: .green)
        var document = ScreenshotAnnotationDocument()
        document.append(.rect(CGRect(x: 0, y: 0, width: 1, height: 1)))
        document.undo()
        let rendered = ScreenshotAnnotationRenderer.render(image: image, document: document)
        XCTAssertTrue(rendered === image)
    }

    /// Plain glyphs, as typed: no tinted backing box (it read as a highlighter
    /// and hid the screenshot), and a thin halo so the text stays legible.
    func testTextMarkIsPlainGlyphsWithoutABacking() throws {
        try withLightAppearance {
        let image = solidColor(CGSize(width: 120, height: 60), color: .black)
        var document = ScreenshotAnnotationDocument()
        document.append(.text("BUG", CGPoint(x: 10, y: 10)))
        let rendered = ScreenshotAnnotationRenderer.render(image: image, document: document)
        let cg = try XCTUnwrap(rendered.cgImage)
        XCTAssertEqual(cg.width, 120)
        var red = 0, black = 0, halo = 0
        for x in 10..<60 {
            for y in 8..<32 {
                let p = pixel(rendered, x: x, y: y)
                if p[0] > 180 && Int(p[0]) - Int(p[1]) > 60 { red += 1 }
                if p[0] < 20 && p[1] < 20 && p[2] < 20 { black += 1 }
                if p[0] > 200 && p[1] > 200 && p[2] > 200 { halo += 1 }
            }
        }
        XCTAssertGreaterThan(red, 20, "the glyphs are drawn in the mark colour")
        XCTAssertGreaterThan(black, 100, "between and around the glyphs the screenshot shows through: no box")
        XCTAssertGreaterThan(halo, 4, "a halo keeps the glyphs legible over a dark screenshot")
        // Four points left of the anchor — clear of the glyph's left bearing
        // and its 1.2 pt rim — the screenshot is untouched.
        XCTAssertEqual(pixel(rendered, x: 6, y: 14), [0, 0, 0])
        }
    }

    // MARK: - Mosaic

    func testMosaicBlockSideScalesWithTheImageAndNeverShrinksBelowSixPoints() {
        XCTAssertEqual(ScreenshotAnnotationMosaic.blockSide(forImageSize: CGSize(width: 1179, height: 2556)), 64, "longest side / 40")
        XCTAssertEqual(ScreenshotAnnotationMosaic.blockSide(forImageSize: CGSize(width: 100, height: 100)), 6, "the floor keeps text unreadable on small images")
        XCTAssertEqual(ScreenshotAnnotationMosaic.blockSide(forImageSize: CGSize(width: 0, height: 0)), 8)
    }

    func testMosaicMarkBoundsAreStandardizedAndUndoneLikeOtherMarks() {
        var document = ScreenshotAnnotationDocument()
        document.append(.mosaic(CGRect(x: 40, y: 40, width: -20, height: -10)))
        XCTAssertEqual(document.marks.first?.bounds, CGRect(x: 20, y: 30, width: 20, height: 10))
        XCTAssertEqual(document.count, 1)
        XCTAssertEqual(document.undo(), .mosaic(CGRect(x: 40, y: 40, width: -20, height: -10)))
        XCTAssertTrue(document.isEmpty)
    }

    func testMosaicErasesTheDetailUnderItAndLeavesTheRestUntouched() throws {
        let image = checkerboard(CGSize(width: 80, height: 80))
        XCTAssertEqual(distinctColors(image, in: CGRect(x: 10, y: 10, width: 40, height: 40)), 2, "sanity: the source carries the detail")

        var document = ScreenshotAnnotationDocument()
        document.append(.mosaic(CGRect(x: 10, y: 10, width: 40, height: 40)))
        let rendered = ScreenshotAnnotationRenderer.render(image: image, document: document)

        XCTAssertEqual(rendered.cgImage?.width, 80)
        XCTAssertEqual(rendered.cgImage?.height, 80)
        // Inside the mark every 2 pt cell of the checkerboard is averaged into
        // a block. The safety property is what matters: not one pure black or
        // white pixel of the source survives, so neither the text nor its
        // edges can be read back out of the export. (How many grey tones
        // remain depends on the platform's CoreImage; a bare `CIPixellate`
        // keeps the blocks crisp on macOS and would fail this very check.)
        let inside = distinctColors(rendered, in: CGRect(x: 12, y: 12, width: 36, height: 36))
        XCTAssertLessThanOrEqual(inside, 8, "a mosaic keeps a handful of block tones, got \(inside)")
        let survivors = purePixelLocations(rendered, in: CGRect(x: 10, y: 10, width: 40, height: 40))
        XCTAssertTrue(survivors.isEmpty, "no original black or white pixel may survive inside the mosaic; survivors: \(survivors.prefix(12))")
        // Outside the mark the image is byte-for-byte what it was.
        XCTAssertEqual(distinctColors(rendered, in: CGRect(x: 60, y: 60, width: 18, height: 18)), 2, "the untouched area keeps its detail")
        XCTAssertEqual(pixel(rendered, x: 2, y: 2), pixel(image, x: 2, y: 2))
    }

    func testMosaicOutputCannotBeUnpixelatedToTheOriginal() throws {
        // The strongest statement the feature makes: the exported file does
        // not contain the source pixels. Compare the mosaic region of the
        // export against the source: they must differ almost everywhere.
        let image = checkerboard(CGSize(width: 80, height: 80))
        var document = ScreenshotAnnotationDocument()
        document.append(.mosaic(CGRect(x: 10, y: 10, width: 40, height: 40)))
        let rendered = ScreenshotAnnotationRenderer.render(image: image, document: document)
        guard let source = image.cgImage, let output = rendered.cgImage else { return XCTFail("missing bitmaps") }
        func bytes(_ cg: CGImage) -> [UInt8] {
            var data = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
            let context = CGContext(data: &data, width: cg.width, height: cg.height, bitsPerComponent: 8,
                                    bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            return data
        }
        let a = bytes(source), b = bytes(output)
        var changed = 0, total = 0
        for y in 10..<50 { for x in 10..<50 {
            let i = (y * 80 + x) * 4
            total += 1
            if a[i] != b[i] || a[i + 1] != b[i + 1] || a[i + 2] != b[i + 2] { changed += 1 }
        } }
        XCTAssertGreaterThan(Double(changed) / Double(total), 0.9, "the mosaic must replace nearly every source pixel in its region")
    }

    func testMosaicFoldsABlackAndWhiteBoundaryIntoGrey() throws {
        // Two large flat areas meeting at x = 40 under the mark. A mosaic
        // does not repaint a flat area (black far from the edge stays black),
        // but it makes the *boundary* unreadable: the block that straddles the
        // edge averages to grey, and the two tones on either side of it are no
        // longer the source's pure black and white side by side. A bare
        // pixelation keeps black blocks and white blocks right up to the
        // edge, so it fails this.
        let size = CGSize(width: 80, height: 80)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 80))
            UIColor.white.setFill()
            context.fill(CGRect(x: 40, y: 0, width: 40, height: 80))
        }
        var document = ScreenshotAnnotationDocument()
        document.append(.mosaic(CGRect(x: 10, y: 10, width: 60, height: 60)))
        let rendered = ScreenshotAnnotationRenderer.render(image: image, document: document)

        // The block grid is aligned to the mark's origin (x = 10), block 6:
        // 36…42 is the block that straddles the edge at 40.
        let straddling = pixel(rendered, x: 38, y: 40)
        XCTAssertGreaterThan(straddling[0], 8, "the block over the boundary is no longer source black")
        XCTAssertLessThan(straddling[0], 247, "the block over the boundary is no longer source white")
        // The two blocks either side of the edge carry the averaged tone of
        // their side, not a hairline of the original: read across the edge.
        let across = (36...47).map { pixel(rendered, x: $0, y: 40)[0] }
        XCTAssertFalse(across.contains(0) && across.contains(255),
                       "pure source black and white must not sit next to each other across the edge, got \(across)")
        // Far from the edge a flat area keeps its tone: a mosaic is not a repaint.
        XCTAssertEqual(pixel(rendered, x: 14, y: 14), [0, 0, 0])
        XCTAssertEqual(pixel(rendered, x: 66, y: 66), [255, 255, 255])
        // Outside the mark the source is untouched.
        XCTAssertEqual(pixel(rendered, x: 75, y: 75), [255, 255, 255])
        XCTAssertEqual(pixel(rendered, x: 4, y: 4), [0, 0, 0])
    }

    func testMosaicCoversEveryPixelTheMarkTouchesEvenOffThePixelGrid() throws {
        // A mark whose edges fall between pixels must not leave a hairline of
        // the original along its border: the tile is grown to the pixels the
        // rect touches.
        let image = checkerboard(CGSize(width: 80, height: 80))
        let covered = ScreenshotAnnotationMosaic.coveredRect(for: CGRect(x: 10.4, y: 10.6, width: 39.3, height: 38.7), image: image)
        XCTAssertEqual(covered.minX, 10, accuracy: 0.001)
        XCTAssertEqual(covered.minY, 10, accuracy: 0.001)
        XCTAssertEqual(covered.maxX, 50, accuracy: 0.001)
        XCTAssertEqual(covered.maxY, 50, accuracy: 0.001)

        var document = ScreenshotAnnotationDocument()
        document.append(.mosaic(CGRect(x: 10.4, y: 10.6, width: 39.3, height: 38.7)))
        let rendered = ScreenshotAnnotationRenderer.render(image: image, document: document)
        XCTAssertTrue(purePixelLocations(rendered, in: CGRect(x: 10, y: 10, width: 40, height: 40)).isEmpty,
                      "every touched pixel is mosaic, edge ones included")
        XCTAssertEqual(distinctColors(rendered, in: CGRect(x: 52, y: 52, width: 10, height: 10)), 2, "beyond the covered rect the original is intact")
    }

    func testMosaicRectClampedToTheImageEdges() throws {
        let image = solidColor(CGSize(width: 40, height: 40), color: .white)
        XCTAssertNotNil(ScreenshotAnnotationMosaic.render(image: image, imageRect: CGRect(x: 30, y: 30, width: 50, height: 50)), "a rect running off the edge is clipped, not dropped")
        XCTAssertNil(ScreenshotAnnotationMosaic.render(image: image, imageRect: CGRect(x: 60, y: 60, width: 10, height: 10)), "a rect entirely outside has nothing to pixelate")
        XCTAssertNil(ScreenshotAnnotationMosaic.render(image: image, imageRect: CGRect(x: 0, y: 0, width: 0, height: 0)))
    }

    // MARK: - Marks are visible while editing

    /// The marks are drawn on a transparent overlay above the screenshot.
    /// Drawn on the canvas itself they sat beneath the opaque image and the
    /// user annotated blind, seeing the result only after sending — seen on
    /// an iPhone 13 running build 184. This renders the real canvas view
    /// hierarchy and reads the pixel on a rectangle mark's edge.
    @MainActor
    func testMarksAreVisibleAboveTheScreenshotWhileEditing() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        let canvas = ScreenshotAnnotationCanvasView(image: solidColor(CGSize(width: 200, height: 200), color: .white))
        canvas.frame = window.bounds
        window.addSubview(canvas)
        window.makeKeyAndVisible()
        canvas.layoutIfNeeded()
        defer { window.isHidden = true }

        canvas.append(.rect(CGRect(x: 20, y: 20, width: 160, height: 160)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let rendered = UIGraphicsImageRenderer(size: canvas.bounds.size, format: format).image { _ in
            canvas.drawHierarchy(in: canvas.bounds, afterScreenUpdates: true)
        }
        // The rectangle's top edge runs through (100, 20); a white pixel there
        // means the mark is hidden under the screenshot.
        XCTAssertFalse(isWhite(pixelColor(of: rendered, at: CGPoint(x: 100, y: 20))),
                       "the rectangle mark must be visible on top of the screenshot")
        XCTAssertTrue(isWhite(pixelColor(of: rendered, at: CGPoint(x: 100, y: 100))),
                      "inside the frame the screenshot stays untouched")
    }

    // MARK: - Zoom and margins (user feedback on build 185)

    private func laidOutCanvas(image: UIImage, size: CGSize) -> (ScreenshotAnnotationCanvasView, UIWindow) {
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        let canvas = ScreenshotAnnotationCanvasView(image: image)
        canvas.frame = window.bounds
        window.addSubview(canvas)
        window.makeKeyAndVisible()
        canvas.layoutIfNeeded()
        return (canvas, window)
    }

    /// Zoom 1 shows the whole picture. The canvas used to fill (aspect-fill),
    /// so a picture not shaped like the screen came up cropped and zoomed in,
    /// with no way back to 100 %.
    func testZoomOneShowsTheWholePictureAndCentresIt() {
        let (canvas, window) = laidOutCanvas(image: solidColor(CGSize(width: 200, height: 100), color: .white),
                                             size: CGSize(width: 200, height: 200))
        defer { window.isHidden = true }
        XCTAssertEqual(canvas.scrollView.contentSize, CGSize(width: 200, height: 100), "the whole picture, not a crop")
        XCTAssertEqual(canvas.scrollView.zoomScale, 1, accuracy: 0.001)
        let inset = canvas.scrollView.contentInset
        XCTAssertEqual(inset.top, 50, accuracy: 0.5, "centred vertically")
        XCTAssertEqual(inset.bottom, 50, accuracy: 0.5)
        XCTAssertEqual(inset.left, 0, accuracy: 0.5)
        XCTAssertEqual(inset.right, 0, accuracy: 0.5)
    }

    /// Zoom 1 shows the whole picture edge to edge, and it stays there. The
    /// band is for a corner of a zoomed picture, not for 100 %: zoomed all
    /// the way out, the picture is the screen and has nowhere to go.
    func testAScreenShapedCaptureFillsTheCanvasAtZoomOneAndStaysPut() {
        let (canvas, window) = laidOutCanvas(image: solidColor(CGSize(width: 200, height: 200), color: .white),
                                             size: CGSize(width: 200, height: 200))
        defer { window.isHidden = true }
        canvas.drawingMargins = UIEdgeInsets(top: 40, left: 14, bottom: 30, right: 14)
        XCTAssertEqual(canvas.scrollView.contentSize, CGSize(width: 200, height: 200))
        XCTAssertEqual(canvas.scrollView.contentInset, .zero, "at zoom 1 the capture is the screen: no band to drag in")
        XCTAssertEqual(canvas.scrollView.adjustedContentInset, .zero, "no safe-area inset added at 100 % either")
        XCTAssertEqual(canvas.scrollView.contentOffset, .zero)
        // Scroll range on both axes is empty (min == max == 0), so a user drag
        // has nowhere to park the picture aside at 100 %.
        let inset = canvas.scrollView.adjustedContentInset
        XCTAssertEqual(-inset.left, canvas.scrollView.contentSize.width - canvas.bounds.width + inset.right, accuracy: 0.5)
        XCTAssertEqual(-inset.top, canvas.scrollView.contentSize.height - canvas.bounds.height + inset.bottom, accuracy: 0.5)
        XCTAssertTrue(canvas.isOnPicture(CGPoint(x: 2, y: 2)), "the corner is still in the corner")
        XCTAssertTrue(canvas.isOnPicture(CGPoint(x: 198, y: 198)), "and so is the other one")
        // A tap on the status bar must not move it either, and UIKit must not
        // add safe-area insets on top of `drawingMargins` (or at 100 %).
        XCTAssertFalse(canvas.scrollView.scrollsToTop)
        XCTAssertEqual(canvas.scrollView.contentInsetAdjustmentBehavior, .never)
    }

    /// Zoomed in, the bottom-right corner can be dragged in by the margins
    /// (the top bar and the floating unit cover the edges). A flat 20 pt
    /// left it under the unit and the corner "bounced back" with no room.
    func testZoomedInTheBottomRightCornerParksInsideTheMargins() {
        let (canvas, window) = laidOutCanvas(image: solidColor(CGSize(width: 200, height: 200), color: .white),
                                             size: CGSize(width: 200, height: 200))
        defer { window.isHidden = true }
        canvas.drawingMargins = UIEdgeInsets(top: 60, left: 10, bottom: 80, right: 20)
        XCTAssertEqual(canvas.scrollView.contentInset, .zero, "not zoomed yet: no margins")
        canvas.scrollView.setZoomScale(2, animated: false)
        canvas.layoutIfNeeded()
        XCTAssertEqual(canvas.scrollView.contentSize, CGSize(width: 400, height: 400))
        let inset = canvas.scrollView.contentInset
        XCTAssertEqual(inset.top, 60, accuracy: 0.5)
        XCTAssertEqual(inset.left, 10, accuracy: 0.5)
        XCTAssertEqual(inset.bottom, 80, accuracy: 0.5)
        XCTAssertEqual(inset.right, 20, accuracy: 0.5)
        // The furthest the corner can travel: content − canvas + inset.
        let furthest = CGPoint(x: 400 - 200 + inset.right, y: 400 - 200 + inset.bottom)
        canvas.scrollView.setContentOffset(furthest, animated: false)
        XCTAssertEqual(canvas.scrollView.contentOffset.x, furthest.x, accuracy: 0.5)
        XCTAssertEqual(canvas.scrollView.contentOffset.y, furthest.y, accuracy: 0.5)
        // Where that leaves the picture's bottom-right corner on screen.
        let corner = CGPoint(x: 400 - canvas.scrollView.contentOffset.x, y: 400 - canvas.scrollView.contentOffset.y)
        XCTAssertEqual(200 - corner.x, 20, accuracy: 0.5, "a 20 pt gap on the right")
        XCTAssertEqual(200 - corner.y, 80, accuracy: 0.5, "an 80 pt gap at the bottom")
    }

    /// With a drawing tool in hand the picture is moved with two fingers,
    /// with the number or text tool with one — and both reach the same
    /// place: zoomed in, every tool lets the picture be dragged until its
    /// top-left corner sits in the band, clear of the top bar.
    func testZoomedInTheTopLeftCornerCanBeDraggedInWithEveryTool() {
        let (canvas, window) = laidOutCanvas(image: solidColor(CGSize(width: 200, height: 200), color: .white),
                                             size: CGSize(width: 200, height: 200))
        defer { window.isHidden = true }
        let margins = UIEdgeInsets(top: 60, left: 14, bottom: 80, right: 14)
        canvas.drawingMargins = margins
        for tool in [ScreenshotAnnotationCanvasView.Tool.marker, .text, .brush, .rect, .mosaic] {
            canvas.tool = tool
            XCTAssertEqual(canvas.scrollView.panGestureRecognizer.minimumNumberOfTouches,
                           tool.drags ? 2 : 1, "\(tool): fingers that move the picture")
            canvas.scrollView.setZoomScale(2, animated: false)
            XCTAssertEqual(canvas.scrollView.contentInset, margins, "\(tool): the band is in range once zoomed")
            canvas.scrollView.setContentOffset(CGPoint(x: -14, y: -60), animated: false)
            XCTAssertEqual(canvas.scrollView.contentOffset, CGPoint(x: -14, y: -60), "\(tool): the corner parks in the band")
            XCTAssertFalse(canvas.isOnPicture(CGPoint(x: 2, y: 2)), "\(tool): the screen's corner is band")
            XCTAssertTrue(canvas.isOnPicture(CGPoint(x: 20, y: 66)), "\(tool): the picture's corner sits just inside it")
            canvas.scrollView.setZoomScale(1, animated: false)
        }
    }

    /// A mark is glued to the picture. The marks live in a layer of their own
    /// above the scroll view, at `-contentOffset`, and nothing drew them again
    /// when the picture scrolled: every drag left them behind, and so did the
    /// correction the scroll view makes when a pinch ends (seen as the strokes
    /// drifting on zoom).
    func testMarksStayGluedToThePictureWhenItScrolls() {
        let (canvas, window) = laidOutCanvas(image: solidColor(CGSize(width: 200, height: 200), color: .white),
                                             size: CGSize(width: 200, height: 200))
        defer { window.isHidden = true }
        canvas.drawingMargins = UIEdgeInsets(top: 40, left: 14, bottom: 30, right: 14)
        // Zoomed in (2×, the middle of the picture showing): the margins
        // apply from here on, so there is a range to scroll in.
        canvas.scrollView.setZoomScale(2, animated: false)
        canvas.placeMarker(atImage: CGPoint(x: 100, y: 100))
        assertNumber(at: canvas.toScreen(CGPoint(x: 100, y: 100)), in: canvas)
        // Dragged: the picture moves up and left by (150, 180), and so does the number.
        canvas.scrollView.setContentOffset(CGPoint(x: 150, y: 180), animated: false)
        assertNumber(at: CGPoint(x: 50, y: 20), in: canvas)
        // And after another zoom step, with the offset put back to the corner.
        canvas.scrollView.setZoomScale(1.5, animated: false)
        canvas.scrollView.setContentOffset(.zero, animated: false)
        assertNumber(at: CGPoint(x: 150, y: 150), in: canvas)
    }

    /// The canvas as the screen would show it on its next frame, redraws that
    /// are still pending included.
    private func snapshot(_ canvas: ScreenshotAnnotationCanvasView) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: canvas.bounds.size, format: format).image { _ in
            canvas.drawHierarchy(in: canvas.bounds, afterScreenUpdates: true)
        }
    }

    /// Fails unless the canvas's red number is drawn at a point: the middle
    /// of its red pixels is where it is.
    private func assertNumber(at expected: CGPoint, in canvas: ScreenshotAnnotationCanvasView,
                              file: StaticString = #filePath, line: UInt = #line) {
        let drawn = redCentre(in: snapshot(canvas))
        XCTAssertNotNil(drawn, "no number drawn on the canvas", file: file, line: line)
        guard let drawn else { return }
        XCTAssertEqual(drawn.x, expected.x, accuracy: 1.5, "drawn at \(drawn), expected \(expected)", file: file, line: line)
        XCTAssertEqual(drawn.y, expected.y, accuracy: 1.5, "drawn at \(drawn), expected \(expected)", file: file, line: line)
    }

    /// The middle of the strongly red pixels of a scale-1 bitmap, in its
    /// points: a number's circle and nothing else on a white picture.
    private func redCentre(in image: UIImage) -> CGPoint? {
        guard let cgImage = image.cgImage else { return nil }
        let width = cgImage.width, height = cgImage.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        var sumX = 0.0, sumY = 0.0, count = 0.0
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                if pixels[offset] > 220, pixels[offset + 1] < 130, pixels[offset + 2] < 130 {
                    sumX += Double(x)
                    sumY += Double(y)
                    count += 1
                }
            }
        }
        guard count > 0 else { return nil }
        return CGPoint(x: sumX / count, y: sumY / count)
    }

    // MARK: - Brush and redo (phone-screen editor)

    func testUndoThenRedoRestoresTheMark() {
        var document = ScreenshotAnnotationDocument()
        document.append(.rect(CGRect(x: 0, y: 0, width: 10, height: 10)))
        document.undo()
        XCTAssertTrue(document.isEmpty)
        XCTAssertTrue(document.canRedo)
        document.redo()
        XCTAssertEqual(document.count, 1)
        XCTAssertFalse(document.canRedo)
    }

    func testAppendClearsTheRedoStack() {
        var document = ScreenshotAnnotationDocument()
        document.append(.rect(CGRect(x: 0, y: 0, width: 10, height: 10)))
        document.undo()
        document.append(.text("新", CGPoint(x: 1, y: 1)))
        XCTAssertFalse(document.canRedo, "a new edit invalidates redo")
        XCTAssertEqual(document.count, 1)
    }

    func testBrushMarkBoundsCoverTheTrack() {
        let points = [CGPoint(x: 2, y: 3), CGPoint(x: 8, y: 9)]
        let mark = ScreenshotAnnotation.brush(points, 5)
        XCTAssertEqual(mark.bounds, CGRect(x: 2, y: 3, width: 6, height: 6))
    }

    /// A brush stroke over a white background leaves red pixels on the path
    /// and none far away from it.
    func testRenderDrawsTheBrushStroke() throws {
        let image = solidColor(CGSize(width: 40, height: 40), color: .white)
        var document = ScreenshotAnnotationDocument()
        document.append(.brush([CGPoint(x: 8, y: 8), CGPoint(x: 24, y: 8)], 6))
        let rendered = try XCTUnwrap(ScreenshotAnnotationRenderer.render(image: image, document: document))
        XCTAssertFalse(isWhite(pixelColor(of: rendered, at: CGPoint(x: 16, y: 8))), "the path is annotated")
        XCTAssertTrue(isWhite(pixelColor(of: rendered, at: CGPoint(x: 16, y: 30))), "far from the path the background stays")
    }

    /// A two-line text mark draws a taller backing than the same text on one
    /// line, so Enter really adds a line.
    func testMultiLineTextMarkDrawsTallerThanSingleLine() throws {
        let image = solidColor(CGSize(width: 80, height: 60), color: .white)
        var oneLine = ScreenshotAnnotationDocument()
        oneLine.append(.text("行", CGPoint(x: 10, y: 10)))
        var twoLines = ScreenshotAnnotationDocument()
        twoLines.append(.text("行\n行", CGPoint(x: 10, y: 10)))
        let single = ScreenshotAnnotationRenderer.render(image: image, document: oneLine)
        let double = ScreenshotAnnotationRenderer.render(image: image, document: twoLines)
        XCTAssertEqual(pixelColor(of: single, at: CGPoint(x: 12, y: 16)), pixelColor(of: double, at: CGPoint(x: 12, y: 16)),
                       "the first line is drawn the same")
        XCTAssertNotEqual(pixelColor(of: single, at: CGPoint(x: 12, y: 16 + ScreenshotAnnotationMarkFont.font(scale: 1).lineHeight)),
                          pixelColor(of: double, at: CGPoint(x: 12, y: 16 + ScreenshotAnnotationMarkFont.font(scale: 1).lineHeight)),
                          "the second line only exists in the two-line mark")
    }
}
