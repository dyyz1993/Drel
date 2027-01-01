import UIKit
import WebBridgeKit

/// The screenshot with the user's marks on top, inside a scroll view that
/// handles pinch-zoom (1×–8×) and panning.
///
/// Memory: the view holds the image and a list of vector marks and draws both
/// in `draw(_:)`. Zooming only changes the scroll view's zoom scale, so no
/// bitmap is produced while editing except one pixelated copy of the source,
/// made once when the mosaic brush is first used. The flattened result is
/// made on export by `ScreenshotAnnotationRenderer`.
///
/// Marks are stored in image points, so they stay where they were drawn
/// whatever the zoom level was at the time.
final class ScreenshotAnnotationCanvasView: UIView, UIScrollViewDelegate {
    enum Tool: Equatable {
        /// A tap places the next numbered marker; a drag on a marker moves it.
        case marker
        /// One finger drags out a rectangle mark; pinch zooms.
        case rect
        /// A tap places a text mark.
        case text
        /// One finger paints mosaic; pinch zooms.
        case mosaic
        /// One finger draws a freehand stroke; pinch zooms.
        case brush

        /// Whether a one-finger drag draws (and so takes over the scroll
        /// view's pan) rather than panning the canvas.
        var drags: Bool { self == .rect || self == .mosaic || self == .brush }
    }

    /// 细 / 中 / 粗 three presets; image points.
    static let brushWidthPresets: [CGFloat] = [3, 5, 9]

    /// Width of brush strokes in image points.
    var brushWidth: CGFloat = 5 {
        didSet { marksOverlay.setNeedsDisplay() }
    }

    var tool: Tool = .marker {
        // With a drawing tool a one-finger drag draws and panning takes two
        // fingers; with the number or text tool one finger pans the canvas.
        // Pinch zoom is a separate recognizer and stays available either way.
        didSet {
            scrollView.panGestureRecognizer.minimumNumberOfTouches = tool.drags ? 2 : 1
            if tool == .mosaic { prepareMosaicSource() }
            marksOverlay.setNeedsDisplay()
        }
    }

    /// The user tapped a spot with the text tool; the canvas expects
    /// `commitText(_:)` or `cancelText()` next. The point is in the canvas's
    /// own coordinates, for the editor box to be placed there.
    var onTextRequested: ((CGPoint) -> Void)?
    var onDocumentChanged: (() -> Void)?
    var onMarkerPlaced: ((Int) -> Void)?
    var onMarkerSelected: ((Int) -> Void)?
    /// The selected marker is gone (undone), so its note field should close.
    var onMarkerDeselected: (() -> Void)?
    /// A tap landed on the black band around the picture.
    var onInvalidTap: (() -> Void)?
    var onMarkerLimitReached: (() -> Void)?
    /// A marker was tapped while another tool was active: the canvas switched
    /// to the number tool and the dock must follow.
    var onToolChanged: ((Tool) -> Void)?
    var onZoomChanged: ((CGFloat) -> Void)?
    /// A drag (drawing, panning or moving a marker) started: whatever covers
    /// the canvas — the keyboard — should get out of the way.
    var onDragBegan: (() -> Void)?

    var document = ScreenshotAnnotationDocument()
    var selectedMarkerIndex: Int?

    let scrollView = UIScrollView()
    private let imageView = UIImageView()
    /// Transparent layer above the scroll view that draws the marks. A view's
    /// own `draw(_:)` renders *beneath* its subviews, so marks drawn on the
    /// canvas itself were hidden under the opaque screenshot: the user
    /// annotated blind and only saw the result after sending (seen on an
    /// iPhone 13 running build 184). The overlay sits above the image and
    /// lets every touch through to the scroll view and the drawing gestures.
    let marksOverlay = MarksOverlay()
    var drafting: CGRect?
    var draftingStroke: [CGPoint]?
    var draftingMosaic: [CGPoint]?
    var pendingTextPoint: CGPoint?
    /// The marker being dragged: where it came from and how far it moved.
    var markerDrag: (index: Int, origin: CGPoint, offset: CGPoint, moved: Bool)?
    /// The source pixelated once, for brush-painted mosaic.
    private var pixelatedSource: CGImage?
    private var isPreparingMosaicSource = false
    /// The frame tool's pixelated tiles, by the mark's rect. A tile depends
    /// on nothing but the picture and that rect, and the marks are drawn
    /// again on every scroll frame.
    /// NSValue keeps the full rectangle on iOS 15–17, before CGRect was Hashable.
    private var mosaicTiles: [NSValue: CGImage] = [:]

    private var fittedScale: CGFloat = 1
    private var laidOutBoundsSize: CGSize = .zero
    let drawingPan = UIPanGestureRecognizer()
    let tap = UITapGestureRecognizer()

    init(image: UIImage) {
        imageView.image = image
        imageView.contentMode = .scaleToFill
        // Touches land on the image view (it fills the content), so the
        // drawing recognizers are attached there and win over the scroll.
        imageView.isUserInteractionEnabled = true
        super.init(frame: .zero)
        backgroundColor = UIColor.black
        scrollView.delegate = self
        scrollView.accessibilityIdentifier = "annotation.canvas"
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.bouncesZoom = true
        // A tap on the status bar must not throw a zoomed picture to the
        // corner of its range: with a band dragged in that would move the
        // picture by the whole band.
        scrollView.scrollsToTop = false
        // `drawingMargins` already includes the safe area (top bar and dock
        // live inside it); letting UIKit add `safeAreaInsets` again doubled
        // the top band and let a 100 % picture scroll vertically.
        scrollView.contentInsetAdjustmentBehavior = .never
        // The note field's keyboard must not add room at the bottom of the
        // picture: the field sits at the top and the canvas stays put.
        if #available(iOS 17.0, *) { scrollView.allowsKeyboardScrolling = false }
        addSubview(scrollView)
        scrollView.addSubview(imageView)
        marksOverlay.isUserInteractionEnabled = false
        marksOverlay.drawMarks = { [weak self] in self?.drawMarks() }
        addSubview(marksOverlay)
        // The scroll view's own pan pans with two fingers while a drawing
        // tool is active and with one otherwise; a one-finger drag with a
        // drawing tool belongs to `handlePan` below.
        scrollView.panGestureRecognizer.isEnabled = true
        scrollView.panGestureRecognizer.minimumNumberOfTouches = 1
        drawingPan.addTarget(self, action: #selector(handlePan(_:)))
        drawingPan.maximumNumberOfTouches = 1
        drawingPan.delegate = self
        imageView.addGestureRecognizer(drawingPan)
        tap.addTarget(self, action: #selector(handleTap(_:)))
        // On the scroll view, not the image: a tap on the black band around
        // the picture has to be heard too ("黑边上不能标").
        tap.delegate = self
        scrollView.addGestureRecognizer(tap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    var image: UIImage? { imageView.image }
    var canUndo: Bool { document.canUndo }
    var canRedo: Bool { document.canRedo }

    override func layoutSubviews() {
        super.layoutSubviews()
        scrollView.frame = bounds
        marksOverlay.frame = bounds
        // Only reset the base image frame when the canvas size genuinely
        // changes; resetting `imageView.frame` / `contentSize` while zoomed in
        // collapses the scroll view back to zoom-1 bounds.
        if bounds.size != laidOutBoundsSize {
            laidOutBoundsSize = bounds.size
            layoutImage()
        } else {
            refreshInsets()
            marksOverlay.setNeedsDisplay()
        }
    }

    /// Sizes the content so the whole image is visible at zoom 1 — "缩到
    /// 100% 看到整张图" — and can be magnified up to 8× from there. It used
    /// to fill the canvas (aspect-fill), which cropped any picture that was
    /// not shaped like the screen and left it zoomed in with no way back.
    private func layoutImage() {
        guard let image, bounds.width > 0, bounds.height > 0, image.size.width > 0, image.size.height > 0 else { return }
        let ratio = min(bounds.width / image.size.width, bounds.height / image.size.height)
        fittedScale = ratio
        let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 8
        if scrollView.zoomScale != 1 { scrollView.zoomScale = 1 }
        imageView.frame = CGRect(origin: .zero, size: size)
        scrollView.contentSize = size
        refreshInsets()
        marksOverlay.setNeedsDisplay()
    }

    /// Room around the picture once it is zoomed in, so any corner can be
    /// dragged clear of what covers it and a black band can be parked beside
    /// it. Set by the controller from its layout.
    var drawingMargins: UIEdgeInsets = .zero {
        didSet { refreshInsets() }
    }

    /// Insets, per dimension: the picture centred when it is narrower or
    /// shorter than the canvas; the drawing margins once it overflows
    /// (i.e. once it is zoomed in). At exactly zoom 1 a screen-shaped
    /// capture fills the canvas, gets no inset and cannot be dragged aside:
    /// the band is for working on a corner of a zoomed picture, and zoomed
    /// all the way out the picture is the screen. The offset is never reset
    /// after a zoom, so a band the user dragged in stays there.
    func refreshInsets() {
        let zoomed = scrollView.zoomScale > scrollView.minimumZoomScale + 0.001
        let horizontal = bounds.width - scrollView.contentSize.width
        let vertical = bounds.height - scrollView.contentSize.height
        scrollView.contentInset = UIEdgeInsets(
            top: vertical > 0.5 ? vertical / 2 : (zoomed ? drawingMargins.top : 0),
            left: horizontal > 0.5 ? horizontal / 2 : (zoomed ? drawingMargins.left : 0),
            bottom: vertical > 0.5 ? vertical / 2 : (zoomed ? drawingMargins.bottom : 0),
            right: horizontal > 0.5 ? horizontal / 2 : (zoomed ? drawingMargins.right : 0)
        )
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    /// Doubles as the recognizers' delegate callback (same selector): the
    /// scroll view must not swallow a drag that starts on a marker while the
    /// number tool is active — the drawing pan moves the marker.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === scrollView.panGestureRecognizer, tool == .marker {
            return markerIndex(at: gestureRecognizer.location(in: self)) == nil
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        refreshInsets()
        marksOverlay.setNeedsDisplay()
        onZoomChanged?(scrollView.zoomScale)
    }

    /// The marks are drawn in a layer of their own above the scroll view, at
    /// `-contentOffset` in the canvas's coordinates. Everything that moves
    /// the picture without a zoom step — a drag, the correction the scroll
    /// view makes when a pinch ends, a bounce — has to draw them again, or
    /// they stay where they were while the picture moves out from under
    /// them: the strokes "drifting" when the picture was zoomed or dragged.
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        marksOverlay.setNeedsDisplay()
    }

    // MARK: - Coordinates

    /// Screen points per image point at the current zoom.
    var screenScale: CGFloat { fittedScale * scrollView.zoomScale }
    /// Where the picture's top-left corner sits in the canvas. The scroll
    /// view places its content at `-contentOffset`; the content inset only
    /// widens the range the offset may take (it was subtracted here as well,
    /// so with a band showing every mark landed one inset too high).
    var imageOrigin: CGPoint {
        CGPoint(x: -scrollView.contentOffset.x, y: -scrollView.contentOffset.y)
    }

    func toImage(_ point: CGPoint) -> CGPoint {
        let origin = imageOrigin
        let scale = max(screenScale, 0.0001)
        return CGPoint(x: (point.x - origin.x) / scale, y: (point.y - origin.y) / scale)
    }

    func toScreen(_ point: CGPoint) -> CGPoint {
        let origin = imageOrigin
        return CGPoint(x: point.x * screenScale + origin.x, y: point.y * screenScale + origin.y)
    }

    /// Whether a canvas point is on the picture itself, not on the band
    /// around it. `imageView.frame` is in content coordinates.
    func isOnPicture(_ point: CGPoint) -> Bool {
        imageView.frame.contains(CGPoint(x: point.x + scrollView.contentOffset.x,
                                         y: point.y + scrollView.contentOffset.y))
    }

    // MARK: - Document

    func changed() {
        marksOverlay.setNeedsDisplay()
        onDocumentChanged?()
    }

    /// Appends a mark and redraws the overlay. The gesture handlers go
    /// through here, so tests can place a mark without synthesising touches.
    func append(_ mark: ScreenshotAnnotation) {
        document.append(mark)
        changed()
    }

    func undo() {
        document.undo()
        drafting = nil
        draftingStroke = nil
        draftingMosaic = nil
        if let selected = selectedMarkerIndex, document.markerCentre(of: selected) == nil {
            selectedMarkerIndex = nil
            onMarkerDeselected?()
        }
        changed()
    }

    func redo() {
        document.redo()
        changed()
    }

    func removeAll() {
        document.removeAll()
        drafting = nil
        draftingStroke = nil
        draftingMosaic = nil
        selectedMarkerIndex = nil
        onMarkerDeselected?()
        changed()
    }

    // MARK: - Mosaic source

    /// The pixelated copy of the source is made off the main thread the
    /// first time the mosaic brush is picked, so the first stroke does not
    /// hitch. A `CGImage` is immutable, so handing it over is safe.
    private func prepareMosaicSource() {
        guard pixelatedSource == nil, !isPreparingMosaicSource, let source = image else { return }
        isPreparingMosaicSource = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let tile = ScreenshotAnnotationMosaic.pixelated(image: source)
            DispatchQueue.main.async {
                guard let self else { return }
                self.pixelatedSource = tile
                self.isPreparingMosaicSource = false
                self.marksOverlay.setNeedsDisplay()
            }
        }
    }

    /// Draws the pixelated source clipped to the painted circles, in the
    /// overlay's coordinate space. Falls back to nothing while the copy is
    /// still being made (one frame at most).
    private func drawBrushMosaic(_ points: [CGPoint], in context: CGContext) {
        guard let image, let source = pixelatedSource ?? onDemandMosaicSource() else { return }
        let origin = imageOrigin
        context.saveGState()
        context.addPath(ScreenshotAnnotationMosaic.brushPath(points, radius: ScreenshotAnnotation.mosaicBrushRadius,
                                                             scale: screenScale, offset: origin))
        context.clip()
        UIImage(cgImage: source).draw(in: CGRect(origin: origin,
                                                  size: CGSize(width: image.size.width * screenScale,
                                                               height: image.size.height * screenScale)))
        context.restoreGState()
    }

    private func onDemandMosaicSource() -> CGImage? {
        guard let image else { return nil }
        let tile = ScreenshotAnnotationMosaic.pixelated(image: image)
        pixelatedSource = tile
        return tile
    }

    // MARK: - Drawing

    /// Draws the marks into the current graphics context (the overlay's).
    /// Marks are mapped from image points into the canvas's coordinate space,
    /// so they scroll and zoom with the image; markers keep their size.
    private func drawMarks() {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let scale = screenScale
        let toScreen = { (point: CGPoint) -> CGPoint in
            CGPoint(x: point.x * scale + self.imageOrigin.x, y: point.y * scale + self.imageOrigin.y)
        }
        for mark in document.marks {
            switch mark {
            case .mosaic(let imageRect):
                guard let image else { continue }
                let tile: CGImage
                let key = NSValue(cgRect: imageRect)
                if let made = mosaicTiles[key] {
                    tile = made
                } else if let made = ScreenshotAnnotationMosaic.render(image: image, imageRect: imageRect) {
                    mosaicTiles[key] = made
                    tile = made
                } else {
                    continue
                }
                let covered = ScreenshotAnnotationMosaic.coveredRect(for: imageRect, image: image)
                UIImage(cgImage: tile).draw(in: CGRect(origin: toScreen(covered.origin),
                                                       size: CGSize(width: covered.width * scale, height: covered.height * scale)))
            case .mosaicBrush(let points):
                drawBrushMosaic(points, in: context)
            case .brush(let points, let width):
                drawBrush(points, width: width, toScreen: toScreen)
            case .rect(let imageRect):
                let frame = CGRect(origin: toScreen(imageRect.origin),
                                   size: CGSize(width: imageRect.width * scale, height: imageRect.height * scale))
                let path = UIBezierPath(roundedRect: frame, cornerRadius: 2)
                path.lineWidth = 2.5
                path.lineJoinStyle = .round
                ThemeTokens.Color.annotationMark.setStroke()
                path.stroke()
            case .text(let text, let point):
                ScreenshotAnnotationMarkText.draw(text, at: toScreen(point), scale: scale)
            case .marker:
                continue
            }
        }
        // Markers last, so nothing the user draws hides a number.
        for marker in document.markers {
            guard let index = marker.markerIndex, index != markerDrag?.index, let centre = marker.markerCentre else { continue }
            ScreenshotAnnotationMarkers.draw(index, at: toScreen(centre), diameter: ScreenshotAnnotation.markerDiameter,
                                             selected: index == selectedMarkerIndex, in: context)
        }
        if let drag = markerDrag {
            let centre = CGPoint(x: drag.origin.x * scale + imageOrigin.x + drag.offset.x,
                                 y: drag.origin.y * scale + imageOrigin.y + drag.offset.y)
            ScreenshotAnnotationMarkers.draw(drag.index, at: centre, diameter: ScreenshotAnnotation.markerDiameter,
                                             selected: true, in: context)
        }
        if let stroke = draftingStroke {
            drawBrush(stroke, width: brushWidth, toScreen: toScreen)
        }
        if let draftingMosaic {
            drawBrushMosaic(draftingMosaic, in: context)
        }
        if let drafting {
            let frame = CGRect(origin: toScreen(drafting.origin),
                               size: CGSize(width: drafting.width * scale, height: drafting.height * scale))
            let path = UIBezierPath(roundedRect: frame.standardized, cornerRadius: 2)
            path.lineWidth = 2.5
            ThemeTokens.Color.annotationMark.setStroke()
            path.stroke()
        }
    }

    /// One freehand stroke on screen: a rounded polyline whose width follows
    /// the current brush setting (scaled with the zoom so it stays WYSIWYG).
    private func drawBrush(_ points: [CGPoint], width: CGFloat, toScreen: (CGPoint) -> CGPoint) {
        guard let first = points.first else { return }
        let path = UIBezierPath()
        path.move(to: toScreen(first))
        for point in points.dropFirst() { path.addLine(to: toScreen(point)) }
        if points.count == 1 { path.addLine(to: toScreen(first)) }
        path.lineWidth = max(1, width * screenScale)
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        ThemeTokens.Color.annotationMark.setStroke()
        path.stroke()
    }
}

/// A transparent pass-through view whose only job is to draw the marks above
/// the screenshot. Touches are not intercepted, so the scroll view and the
/// drawing gestures underneath keep receiving them.
final class MarksOverlay: UIView {
    var drawMarks: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func draw(_ rect: CGRect) {
        drawMarks?()
    }
}
