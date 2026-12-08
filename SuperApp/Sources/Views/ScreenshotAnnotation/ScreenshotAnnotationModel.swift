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
    /// A mosaic painted with a brush: circles of `mosaicBrushRadius` image
    /// points along the finger track. Like `mosaic`, only the shape is
    /// stored; the pixels come from the source on every draw.
    case mosaicBrush([CGPoint])
    /// A freehand stroke in image points, drawn with the brush at the given
    /// width. The points are the raw finger track, so undo removes the whole
    /// stroke in one step.
    case brush([CGPoint], CGFloat)
    /// A numbered marker, its centre in image points. The number is drawn on
    /// the picture; the note the user typed for it never is.
    case marker(Int, CGPoint)

    /// Diameter of a numbered marker, in screen points on the canvas and in
    /// image points in the export.
    static let markerDiameter: CGFloat = 30
    /// Radius of the mosaic brush, in image points, and how far apart its
    /// circles are placed along the track.
    static let mosaicBrushRadius: CGFloat = 26
    static let mosaicBrushSpacing: CGFloat = 6

    /// Normalized rect for `case rect` / `case mosaic`, or the anchor point's
    /// bounding box for text.
    var bounds: CGRect {
        switch self {
        case .rect(let rect): return rect.standardized
        case .mosaic(let rect): return rect.standardized
        case .text(_, let point): return CGRect(x: point.x, y: point.y, width: 0, height: 0)
        case .mosaicBrush(let points):
            return Self.trackBounds(points).insetBy(dx: -Self.mosaicBrushRadius, dy: -Self.mosaicBrushRadius)
        case .brush(let points, _):
            return Self.trackBounds(points)
        case .marker(_, let centre):
            return CGRect(x: centre.x - Self.markerDiameter / 2, y: centre.y - Self.markerDiameter / 2,
                          width: Self.markerDiameter, height: Self.markerDiameter)
        }
    }

    private static func trackBounds(_ points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        return points.dropFirst().reduce(CGRect(x: first.x, y: first.y, width: 0, height: 0)) {
            $0.union(CGRect(x: $1.x, y: $1.y, width: 0, height: 0))
        }
    }

    /// The number of a `.marker`, nil for every other mark.
    var markerIndex: Int? {
        if case .marker(let index, _) = self { return index }
        return nil
    }

    /// Where a `.marker` sits, nil for every other mark.
    var markerCentre: CGPoint? {
        if case .marker(_, let centre) = self { return centre }
        return nil
    }
}

/// The marks on one screenshot plus the undo stack. The canvas owns an
/// instance. History is a list of whole-document snapshots — marks, the
/// notes typed for the markers, and the next marker number together — so one
/// undo step takes back a marker *with* its note, or a marker move, exactly
/// like the others. The model never stores the image.
struct ScreenshotAnnotationDocument: Equatable {
    /// Markers are numbered 1…10 and the numbers never refill: delete ② and
    /// the next one is still ④, so the notes the user already wrote keep
    /// pointing at the right numbers.
    static let maximumMarkers = 10
    static let historyLimit = 80

    private struct Snapshot: Equatable {
        var marks: [ScreenshotAnnotation] = []
        var noteTexts: [Int: String] = [:]
        var nextMarkerIndex = 1
    }

    /// A note the user actually wrote, with the marker it belongs to.
    struct SpokenNote: Equatable {
        let index: Int
        let text: String
        let centre: CGPoint
    }

    private(set) var marks: [ScreenshotAnnotation] = []
    /// What the user typed for each marker number, as typed (not trimmed).
    private(set) var noteTexts: [Int: String] = [:]
    /// The number the next marker gets.
    private(set) var nextMarkerIndex = 1
    /// The document before each edit, oldest first.
    private var undoStack: [Snapshot] = []
    /// The document as it was when each edit was undone, oldest first.
    private var redoStack: [Snapshot] = []

    var isEmpty: Bool { marks.isEmpty }
    var count: Int { marks.count }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var canPlaceMarker: Bool { nextMarkerIndex <= Self.maximumMarkers }

    var markers: [ScreenshotAnnotation] {
        marks.filter { $0.markerIndex != nil }
    }

    /// The notes that say something, trimmed and in number order. A marker
    /// nobody wrote anything for is not in here: "只有序号也可以".
    var spokenNotes: [SpokenNote] {
        markers.sorted { ($0.markerIndex ?? 0) < ($1.markerIndex ?? 0) }.compactMap { marker in
            guard let index = marker.markerIndex, let centre = marker.markerCentre,
                  let text = noteTexts[index]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { return nil }
            return SpokenNote(index: index, text: text, centre: centre)
        }
    }

    func note(for index: Int) -> String {
        noteTexts[index] ?? ""
    }

    func markerCentre(of index: Int) -> CGPoint? {
        marks.first { $0.markerIndex == index }?.markerCentre
    }

    private var snapshot: Snapshot {
        Snapshot(marks: marks, noteTexts: noteTexts, nextMarkerIndex: nextMarkerIndex)
    }

    private mutating func restore(_ snapshot: Snapshot) {
        marks = snapshot.marks
        noteTexts = snapshot.noteTexts
        nextMarkerIndex = snapshot.nextMarkerIndex
    }

    /// Records the document as it is now, so the edit that follows can be
    /// undone as one step. Any new edit invalidates redo.
    private mutating func recordChange() {
        undoStack.append(snapshot)
        if undoStack.count > Self.historyLimit { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    /// The mark an undo or redo took or brought back, when the step was a
    /// plain append; nil when the step was a move, a note, or several marks.
    private static func appendedMark(from before: Snapshot, to after: Snapshot) -> ScreenshotAnnotation? {
        guard after.marks.count == before.marks.count + 1,
              Array(after.marks.dropLast()) == before.marks else { return nil }
        return after.marks.last
    }

    mutating func append(_ mark: ScreenshotAnnotation) {
        recordChange()
        marks.append(mark)
        if let index = mark.markerIndex { nextMarkerIndex = max(nextMarkerIndex, index + 1) }
    }

    /// Removes the last mark and returns it, or nil when there is nothing to undo.
    @discardableResult
    mutating func undo() -> ScreenshotAnnotation? {
        guard let before = undoStack.popLast() else { return nil }
        let after = snapshot
        restore(before)
        redoStack.append(after)
        return Self.appendedMark(from: before, to: after)
    }

    /// Puts the most recently undone mark back, or nil when redo is empty.
    @discardableResult
    mutating func redo() -> ScreenshotAnnotation? {
        guard let after = redoStack.popLast() else { return nil }
        let before = snapshot
        undoStack.append(before)
        restore(after)
        return Self.appendedMark(from: before, to: after)
    }

    mutating func removeAll() {
        restore(Snapshot())
        undoStack.removeAll()
        redoStack.removeAll()
    }

    // MARK: - Markers

    /// Numbers the next marker and places it. False once ten are placed.
    @discardableResult
    mutating func placeMarker(at centre: CGPoint) -> Int? {
        guard canPlaceMarker else { return nil }
        let index = nextMarkerIndex
        append(.marker(index, centre))
        return index
    }

    /// Moves a marker to a new centre; one undo step. False when there is no
    /// such marker.
    @discardableResult
    mutating func moveMarker(_ index: Int, to centre: CGPoint) -> Bool {
        guard let position = marks.firstIndex(where: { $0.markerIndex == index }) else { return false }
        recordChange()
        marks[position] = .marker(index, centre)
        return true
    }

    /// Takes a marker — and its note — off the picture. The number is not
    /// reused; undo brings both back.
    @discardableResult
    mutating func removeMarker(_ index: Int) -> Bool {
        guard let position = marks.firstIndex(where: { $0.markerIndex == index }) else { return false }
        recordChange()
        marks.remove(at: position)
        noteTexts[index] = nil
        return true
    }

    /// Stores what the user typed for a marker, as they type. Not an undo
    /// step of its own: the note belongs to the marker, and undoing the
    /// marker takes the note with it.
    mutating func setNote(_ text: String, for index: Int) {
        noteTexts[index] = text
    }


    /// The notes as `captureScreenshot` hands them to the page: only the
    /// ones that say something, each with where its number sits on the
    /// picture (0–1 from the top-left).
    func captureNotes(imageSize: CGSize) -> [WebCaptureNote] {
        spokenNotes.map { WebCaptureNote(index: $0.index, text: $0.text, center: $0.centre, imageSize: imageSize) }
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
        // Every brush-mosaic mark reads the same pixelated copy of the source.
        var pixelated: CGImage?
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            context.cgContext.saveGState()
            context.cgContext.scaleBy(x: pixelRatio, y: pixelRatio)
            image.draw(in: CGRect(origin: .zero, size: image.size))
            for mark in document.marks where mark.markerIndex == nil {
                if case .mosaicBrush = mark, pixelated == nil {
                    pixelated = ScreenshotAnnotationMosaic.pixelated(image: image)
                }
                draw(mark, in: context.cgContext, source: image, pixelated: pixelated)
            }
            // Markers sit on top of everything, whatever order they came in.
            for mark in document.markers { draw(mark, in: context.cgContext, source: image, pixelated: nil) }
            context.cgContext.restoreGState()
        }
    }

    private static func draw(_ mark: ScreenshotAnnotation, in context: CGContext, source image: UIImage,
                             pixelated: CGImage?) {
        switch mark {
        case .mosaic(let rect):
            // The export context is in image points; the pixelated tile
            // covers the mark's rect in that space (its pixel count is the
            // rect's pixel size, and `UIImage.draw(in:)` scales it back).
            guard let tile = ScreenshotAnnotationMosaic.render(image: image, imageRect: rect) else { return }
            UIImage(cgImage: tile).draw(in: ScreenshotAnnotationMosaic.coveredRect(for: rect.standardized, image: image))
        case .mosaicBrush(let points):
            // The context is already in image points: the path and the tile
            // are both laid out in that space, so nothing is scaled twice.
            guard let pixelated else { return }
            context.saveGState()
            context.addPath(ScreenshotAnnotationMosaic.brushPath(points, radius: ScreenshotAnnotation.mosaicBrushRadius,
                                                                 scale: 1, offset: .zero))
            context.clip()
            UIImage(cgImage: pixelated).draw(in: CGRect(origin: .zero, size: image.size))
            context.restoreGState()
        case .rect(let rect):
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 2)
            path.lineWidth = 2.5
            path.lineJoinStyle = .round
            ThemeTokens.Color.annotationMark.setStroke()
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
            ThemeTokens.Color.annotationMark.setStroke()
            path.stroke()
        case .text(let text, let point):
            // Image points, scale 1: the export must not reflow with the
            // user's Dynamic Type setting or differ from what was on screen.
            ScreenshotAnnotationMarkText.draw(text, at: point, scale: 1)
        case .marker(let index, let centre):
            ScreenshotAnnotationMarkers.draw(index, at: centre, diameter: ScreenshotAnnotation.markerDiameter,
                                             selected: false, in: context)
        }
    }
}
