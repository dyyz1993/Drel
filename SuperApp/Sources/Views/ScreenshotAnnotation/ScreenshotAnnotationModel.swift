import CoreGraphics
import Foundation
import UIKit
import WebBridgeKit

/// One mark the user drew on a screenshot, stored in image coordinates
/// (origin top-left, points of the image's own size) so it does not move when
/// the canvas is zoomed or panned and can be flattened onto the original
/// pixels on export.
enum ScreenshotAnnotation: Equatable {
    /// A rectangle the user dragged out to frame something.
    case rect(CGRect)
    /// Text the user typed, anchored at a point in the image.
    case text(String, CGPoint)
    /// A region the user pixelated to hide what was under it. The pixels are
    /// not stored; the region is re-pixelated from the source on every draw
    /// and on export, so the document stays a list of shapes.
    case mosaic(CGRect)
    /// A freehand stroke in image points, drawn with the brush at the given
    /// width. The points are the raw finger track, so undo removes the whole
    /// stroke in one step.
    case brush([CGPoint], CGFloat)

    /// Normalized rect for `case rect` / `case mosaic`, or the anchor point's
    /// bounding box for text.
    var bounds: CGRect {
        switch self {
        case .rect(let rect): return rect.standardized
        case .mosaic(let rect): return rect.standardized
        case .text(_, let point): return CGRect(x: point.x, y: point.y, width: 0, height: 0)
        case .brush(let points, _):
            guard let first = points.first else { return .zero }
            return points.dropFirst().reduce(CGRect(x: first.x, y: first.y, width: 0, height: 0)) {
                $0.union(CGRect(x: $1.x, y: $1.y, width: 0, height: 0))
            }
        }
    }
}

/// The marks on one screenshot plus the undo stack. The canvas owns an
/// instance; every edit is a single `append`, so undo is one step per mark
/// and the model never needs to store the image.
struct ScreenshotAnnotationDocument: Equatable {
    private(set) var marks: [ScreenshotAnnotation] = []
    /// Marks undone since the last edit; redo pops them back in order.
    private(set) var redoMarks: [ScreenshotAnnotation] = []

    var isEmpty: Bool { marks.isEmpty }
    var count: Int { marks.count }
    var canRedo: Bool { !redoMarks.isEmpty }

    mutating func append(_ mark: ScreenshotAnnotation) {
        marks.append(mark)
        redoMarks.removeAll()
    }

    /// Removes the last mark and returns it, or nil when there is nothing to undo.
    @discardableResult
    mutating func undo() -> ScreenshotAnnotation? {
        guard let mark = marks.popLast() else { return nil }
        redoMarks.append(mark)
        return mark
    }

    /// Puts the most recently undone mark back, or nil when redo is empty.
    @discardableResult
    mutating func redo() -> ScreenshotAnnotation? {
        guard let mark = redoMarks.popLast() else { return nil }
        marks.append(mark)
        return mark
    }

    mutating func removeAll() {
        marks.removeAll()
        redoMarks.removeAll()
    }
}

/// Maps between image coordinates and the on-screen canvas while the user
/// zooms and pans. Everything the user draws is converted to image points
/// before it is stored, so the document stays independent of the view.
struct ScreenshotAnnotationTransform: Equatable {
    /// Scale from image points to screen points.
    var scale: CGFloat
    /// Offset, in screen points, of the image's top-left corner.
    var offset: CGPoint

    init(scale: CGFloat = 1, offset: CGPoint = .zero) {
        self.scale = scale
        self.offset = offset
    }

    func toScreen(_ imagePoint: CGPoint) -> CGPoint {
        CGPoint(x: imagePoint.x * scale + offset.x, y: imagePoint.y * scale + offset.y)
    }

    func toScreen(_ imageRect: CGRect) -> CGRect {
        CGRect(origin: toScreen(imageRect.origin), size: CGSize(width: imageRect.width * scale, height: imageRect.height * scale))
    }

    func toImage(_ screenPoint: CGPoint) -> CGPoint {
        CGPoint(x: (screenPoint.x - offset.x) / scale, y: (screenPoint.y - offset.y) / scale)
    }

    /// The transform that fits an image of `imageSize` inside `canvasSize`
/// with the image's aspect ratio kept, centered, and not upscaled beyond the
/// canvas.
    static func fitting(imageSize: CGSize, in canvasSize: CGSize) -> ScreenshotAnnotationTransform {
        guard imageSize.width > 0, imageSize.height > 0, canvasSize.width > 0, canvasSize.height > 0 else {
            return ScreenshotAnnotationTransform()
        }
        let ratio = min(canvasSize.width / imageSize.width, canvasSize.height / imageSize.height)
        let drawn = CGSize(width: imageSize.width * ratio, height: imageSize.height * ratio)
        return ScreenshotAnnotationTransform(
            scale: ratio,
            offset: CGPoint(x: (canvasSize.width - drawn.width) / 2, y: (canvasSize.height - drawn.height) / 2)
        )
    }
}

/// Flattens the marks onto the screenshot once, at the image's own pixel
/// size. This is the only place a second bitmap is created, and it is the
/// one handed back to the caller; nothing else keeps a copy.
enum ScreenshotAnnotationRenderer {
    static func render(image: UIImage, document: ScreenshotAnnotationDocument) -> UIImage {
        guard !document.isEmpty, let cgImage = image.cgImage else { return image }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return image }
        // Marks live in image *points*; the bitmap has `image.scale` times as
        // many pixels per point.
        let pixelRatio = CGFloat(width) / max(image.size.width, 1)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            context.cgContext.saveGState()
            context.cgContext.scaleBy(x: pixelRatio, y: pixelRatio)
            image.draw(in: CGRect(origin: .zero, size: image.size))
            for mark in document.marks { draw(mark, in: context.cgContext, source: image) }
            context.cgContext.restoreGState()
        }
    }

    private static func draw(_ mark: ScreenshotAnnotation, in context: CGContext, source image: UIImage) {
        switch mark {
        case .mosaic(let rect):
            // The export context is in image points; the pixelated tile
            // covers the mark's rect in that space (its pixel count is the
            // rect's pixel size, and `UIImage.draw(in:)` scales it back).
            guard let tile = ScreenshotAnnotationMosaic.render(image: image, imageRect: rect) else { return }
            UIImage(cgImage: tile).draw(in: ScreenshotAnnotationMosaic.coveredRect(for: rect.standardized, image: image))
        case .rect(let rect):
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 2)
            path.lineWidth = 2.5
            path.lineJoinStyle = .round
            ThemeTokens.Color.error.setStroke()
            path.stroke()
        case .brush(let points, let width):
            guard let first = points.first else { return }
            let path = UIBezierPath()
            path.move(to: first)
            for point in points.dropFirst() { path.addLine(to: point) }
            // A single tap still leaves a dot, not an invisible empty path.
            if points.count == 1 { path.addLine(to: first) }
            path.lineWidth = width
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            ThemeTokens.Color.error.setStroke()
            path.stroke()
        case .text(let text, let point):
            // Sized from the body token but fixed for the export: mark text
            // is laid out in image points and must not reflow with the
            // user's Dynamic Type setting, or the flattened result would not
            // match what was drawn on screen.
            let attributes: [NSAttributedString.Key: Any] = [
                .font: ScreenshotAnnotationMarkFont.font(scale: 1),
                .foregroundColor: ThemeTokens.Color.error
            ]
            let lines = text.components(separatedBy: "\n")
            let widest = lines.map { ($0 as NSString).size(withAttributes: attributes).width }.max() ?? 0
            let lineHeight = attributes[.font] as? UIFont
            let lineAdvance = lineHeight?.lineHeight ?? ScreenshotAnnotationMarkFont.size(of: "国", scale: 1).height
            let drawn = CGSize(width: widest, height: lineAdvance * CGFloat(lines.count))
            // A pale backing keeps typed notes legible over any content.
            let box = CGRect(x: point.x - 3, y: point.y - 2, width: drawn.width + 6, height: drawn.height + 4)
            ThemeTokens.Color.errorSoft.setFill()
            UIBezierPath(roundedRect: box, cornerRadius: 3).fill()
            for (index, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: point.x, y: point.y + lineAdvance * CGFloat(index)), withAttributes: attributes)
            }
        }
    }
}
