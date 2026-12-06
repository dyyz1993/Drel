import UIKit
import WebBridgeKit

/// The screenshot with the user's marks on top, inside a scroll view that
/// handles pinch-zoom (1×–5×) and two-finger pan with the system gestures.
///
/// Memory: the view holds the image and a list of vector marks and draws both
/// in `draw(_:)`. Zooming only changes the scroll view's zoom scale, so no
/// bitmap is ever produced while editing; the single extra bitmap is made on
/// export by `ScreenshotAnnotationRenderer`.
///
/// Marks are stored in image points, so they stay where they were drawn
/// whatever the zoom level was at the time.
final class ScreenshotAnnotationCanvasView: UIView, UIScrollViewDelegate {
    enum Tool: Equatable {
        /// One finger drags out a rectangle mark; pinch zooms.
        case rect
        /// A tap places a text mark.
        case text
        /// One finger drags out a region to pixelate; pinch zooms.
        case mosaic
        /// One finger draws a freehand stroke; pinch zooms.
        case brush

        /// Whether a one-finger drag draws (and so takes over the scroll
        /// view's pan) rather than panning the canvas.
        var drags: Bool { self != .text }
    }

    /// 细 / 中 / 粗 three presets the toolbar cycles through; image points.
    static let brushWidthPresets: [CGFloat] = [3, 5, 9]

    /// Width of brush strokes in image points; the toolbar cycles it.
    var brushWidth: CGFloat = 5 {
        didSet { marksOverlay.setNeedsDisplay() }
    }

    var tool: Tool = .rect {
        // With a drawing tool a one-finger drag draws and panning takes two
        // fingers; with the text tool one finger pans the canvas. Pinch
        // zoom is a separate recognizer and stays available either way.
        didSet {
            scrollView.panGestureRecognizer.minimumNumberOfTouches = tool.drags ? 2 : 1
            marksOverlay.setNeedsDisplay()
        }
    }
    /// The user tapped a spot with the text tool; the canvas expects
    /// `commitText(_:)` or `cancelText()` next.
    var onTextRequested: ((CGPoint) -> Void)?
    var onDocumentChanged: (() -> Void)?

    private(set) var document = ScreenshotAnnotationDocument()

    let scrollView = UIScrollView()
    private let imageView = UIImageView()
    /// Transparent layer above the scroll view that draws the marks. A view's
    /// own `draw(_:)` renders *beneath* its subviews, so marks drawn on the
    /// canvas itself were hidden under the opaque screenshot: the user
    /// annotated blind and only saw the result after sending (seen on an
    /// iPhone 13 running build 184). The overlay sits above the image and
    /// lets every touch through to the scroll view and the drawing gestures.
    private let marksOverlay = MarksOverlay()
    private var drafting: CGRect?
    private var draftingStroke: [CGPoint]?
    private var pendingTextPoint: CGPoint?

    private var fittedScale: CGFloat = 1


    init(image: UIImage) {
        imageView.image = image
        imageView.contentMode = .scaleToFill
        // Touches land on the image view (it fills the content), so the
        // drawing recognizers are attached there and win over the scroll.
        imageView.isUserInteractionEnabled = true
        super.init(frame: .zero)
        backgroundColor = ThemeTokens.Color.backgroundSecondary
        scrollView.delegate = self
        // One accessibility entry point for automation: the scroll view. The
        // canvas around it stays a plain container so its children show up.
        scrollView.accessibilityIdentifier = "annotation.canvas"
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.bouncesZoom = true
        addSubview(scrollView)
        scrollView.addSubview(imageView)
        marksOverlay.isUserInteractionEnabled = false
        marksOverlay.drawMarks = { [weak self] in self?.drawMarks() }
        addSubview(marksOverlay)
        // The scroll view's own pan pans only with two fingers; a one-finger
        // drag belongs to the rect tool below. Pinch-to-zoom is the scroll
        // view's separate recognizer and stays available either way.
        scrollView.panGestureRecognizer.isEnabled = false
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        // Attached to the scroll view so the touch actually lands on it; the
        // delegate makes it win over the scroll view's own pan.
        imageView.addGestureRecognizer(pan)
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        imageView.addGestureRecognizer(tap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    var image: UIImage? { imageView.image }
    var canUndo: Bool { !document.isEmpty }
    var canRedo: Bool { document.canRedo }

    override func layoutSubviews() {
        super.layoutSubviews()
        scrollView.frame = bounds
        marksOverlay.frame = bounds
        layoutImage()
    }

    /// Sizes the content so the image fills the whole canvas at zoom 1 —
    /// "缩回最小就是整个屏幕" — and can be magnified up to 8× from there.
    private func layoutImage() {
        guard let image, bounds.width > 0, bounds.height > 0 else { return }
        let ratio = max(bounds.width / image.size.width, bounds.height / image.size.height)
        fittedScale = ratio
        let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        imageView.frame = CGRect(origin: .zero, size: size)
        scrollView.contentSize = size
        updateInsets()
        marksOverlay.setNeedsDisplay()
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 8
    }

    /// At the minimum zoom the image already covers the whole canvas, so no
    /// inset. Zoomed in, a 20 pt margin on every side lets the user park the
    /// region of interest 20 pt away from the screen edges — room for the
    /// floating toolbar and for the finger drawing the mark.
    private func updateInsets() {
        let margin: CGFloat = scrollView.zoomScale > scrollView.minimumZoomScale + 0.001 ? 20 : 0
        scrollView.contentInset = UIEdgeInsets(top: margin, left: margin, bottom: margin, right: margin)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        updateInsets()
        marksOverlay.setNeedsDisplay()
    }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        scrollView.panGestureRecognizer.isEnabled = false
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        scrollView.panGestureRecognizer.isEnabled = true
    }

    // MARK: - Marks

    /// Appends a mark and redraws the overlay. The gesture handlers go
    /// through here, so tests can place a mark without synthesising touches.
    func append(_ mark: ScreenshotAnnotation) {
        document.append(mark)
        marksOverlay.setNeedsDisplay()
        onDocumentChanged?()
    }

    func undo() {
        document.undo()
        drafting = nil
        draftingStroke = nil
        marksOverlay.setNeedsDisplay()
        onDocumentChanged?()
    }

    func redo() {
        document.redo()
        marksOverlay.setNeedsDisplay()
        onDocumentChanged?()
    }

    func removeAll() {
        document.removeAll()
        drafting = nil
        marksOverlay.setNeedsDisplay()
        onDocumentChanged?()
    }

    func commitText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let point = pendingTextPoint else { return }
        append(.text(trimmed, point))
        pendingTextPoint = nil
    }

    func cancelText() { pendingTextPoint = nil }

    /// Image points per screen point at the current zoom.
    private var pointsPerScreenPoint: CGFloat {
        guard let image else { return 1 }
        return 1 / max(fittedScale * scrollView.zoomScale, 0.0001)
    }

    private func toImage(_ point: CGPoint) -> CGPoint {
        let content = CGPoint(x: point.x + scrollView.contentOffset.x - scrollView.contentInset.left,
                              y: point.y + scrollView.contentOffset.y - scrollView.contentInset.top)
        return CGPoint(x: content.x * pointsPerScreenPoint, y: content.y * pointsPerScreenPoint)
    }

    // MARK: - Drawing

    /// Draws the marks into the current graphics context (the overlay's).
    /// Marks are mapped from image points into the canvas's coordinate space,
    /// so they scroll and zoom with the image.
    private func drawMarks() {
        let scale = fittedScale * scrollView.zoomScale
        let origin = CGPoint(x: scrollView.contentInset.left - scrollView.contentOffset.x,
                             y: scrollView.contentInset.top - scrollView.contentOffset.y)
        func toScreen(_ point: CGPoint) -> CGPoint {
            CGPoint(x: point.x * scale + origin.x, y: point.y * scale + origin.y)
        }
        // Mosaic marks read the source pixels, so they are drawn first and
        // the vector marks on top of them.
        for mark in document.marks {
            switch mark {
            case .mosaic(let imageRect):
                guard let image, let tile = ScreenshotAnnotationMosaic.render(image: image, imageRect: imageRect) else { continue }
                let covered = ScreenshotAnnotationMosaic.coveredRect(for: imageRect, image: image)
                let frame = CGRect(origin: toScreen(covered.origin),
                                   size: CGSize(width: covered.width * scale, height: covered.height * scale))
                UIImage(cgImage: tile).draw(in: frame)
            case .brush(let points, let width):
                drawBrush(points, width: width, screenScale: scale, toScreen: toScreen)
            case .rect, .text:
                continue
            }
        }
        for mark in document.marks {
            switch mark {
            case .mosaic:
                continue
            case .rect(let imageRect):
                let frame = CGRect(origin: toScreen(imageRect.origin),
                                   size: CGSize(width: imageRect.width * scale, height: imageRect.height * scale))
                let path = UIBezierPath(roundedRect: frame, cornerRadius: 2)
                path.lineWidth = 2.5
                path.lineJoinStyle = .round
                ThemeTokens.Color.error.setStroke()
                path.stroke()
            case .brush:
                continue
            case .text(let text, let point):
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: ScreenshotAnnotationMarkFont.font(scale: scale),
                    .foregroundColor: ThemeTokens.Color.error
                ]
                let lines = text.components(separatedBy: "\n")
                let lineFont = ScreenshotAnnotationMarkFont.font(scale: scale)
                let lineAdvance = lineFont.lineHeight
                let widest = lines.map { ($0 as NSString).size(withAttributes: [.font: lineFont]).width }.max() ?? 0
                let size = CGSize(width: widest, height: lineAdvance * CGFloat(lines.count))
                let box = CGRect(x: toScreen(point).x - 3 * scale, y: toScreen(point).y - 2 * scale,
                                 width: size.width + 6 * scale, height: size.height + 4 * scale)
                ThemeTokens.Color.errorSoft.setFill()
                UIBezierPath(roundedRect: box, cornerRadius: 3 * scale).fill()
                for (index, line) in lines.enumerated() {
                    (line as NSString).draw(at: CGPoint(x: toScreen(point).x, y: toScreen(point).y + lineAdvance * CGFloat(index)),
                                            withAttributes: [.font: lineFont, .foregroundColor: ThemeTokens.Color.error])
                }
            }
        }
        if let stroke = draftingStroke {
            drawBrush(stroke, width: brushWidth, screenScale: scale, toScreen: toScreen)
        }
        if let drafting {
            let frame = CGRect(origin: toScreen(drafting.origin),
                               size: CGSize(width: drafting.width * scale, height: drafting.height * scale))
            // While dragging with the mosaic tool the region is already
            // pixelated, so the user sees the redaction before lifting the finger.
            if tool == .mosaic, let image, let tile = ScreenshotAnnotationMosaic.render(image: image, imageRect: drafting) {
                UIImage(cgImage: tile).draw(in: frame)
            }
            let path = UIBezierPath(roundedRect: frame.standardized, cornerRadius: 2)
            path.lineWidth = 2.5
            ThemeTokens.Color.error.setStroke()
            path.stroke()
        }
    }

    /// One freehand stroke on screen: a rounded polyline whose width follows
    /// the current brush setting (scaled with the zoom so it stays WYSIWYG).
    private func drawBrush(_ points: [CGPoint], width: CGFloat, screenScale: CGFloat,
                           toScreen: (CGPoint) -> CGPoint) {
        guard let first = points.first else { return }
        let path = UIBezierPath()
        path.move(to: toScreen(first))
        for point in points.dropFirst() { path.addLine(to: toScreen(point)) }
        if points.count == 1 { path.addLine(to: toScreen(first)) }
        path.lineWidth = max(1, width * screenScale)
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        ThemeTokens.Color.error.setStroke()
        path.stroke()
    }

    // MARK: - Gestures

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard tool == .text else { return }
        let point = recognizer.location(in: self)
        guard imageView.frame.contains(point) else { return }
        pendingTextPoint = toImage(point)
        onTextRequested?(toImage(point))
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        let point = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            guard tool.drags, imageView.frame.contains(point) else { return }
            if tool == .brush {
                draftingStroke = [toImage(point)]
            } else {
                drafting = CGRect(origin: toImage(point), size: .zero)
            }
        case .changed:
            if tool == .brush {
                guard draftingStroke != nil else { return }
                let imagePoint = toImage(point)
                if let last = draftingStroke?.last,
                   abs(last.x - imagePoint.x) < 0.5, abs(last.y - imagePoint.y) < 0.5 { return }
                draftingStroke?.append(imagePoint)
            } else {
                guard let start = drafting?.origin else { return }
                drafting = CGRect(origin: start, size: .zero).union(CGRect(origin: toImage(point), size: .zero))
            }
            marksOverlay.setNeedsDisplay()
        case .ended, .cancelled:
            if tool == .brush, let stroke = draftingStroke {
                append(.brush(stroke, brushWidth))
            } else if let rect = drafting?.standardized {
                let screen = CGRect(origin: .zero, size: CGSize(width: rect.width * fittedScale * scrollView.zoomScale,
                                                                 height: rect.height * fittedScale * scrollView.zoomScale))
                if screen.width >= 6, screen.height >= 6 {
                    append(tool == .mosaic ? .mosaic(rect) : .rect(rect))
                }
            }
            drafting = nil
            draftingStroke = nil
            marksOverlay.setNeedsDisplay()
        default:
            break
        }
    }
}

/// A transparent pass-through view whose only job is to draw the marks above
/// the screenshot. Touches are not intercepted, so the scroll view and the
/// drawing gestures underneath keep receiving them.
private final class MarksOverlay: UIView {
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

extension ScreenshotAnnotationCanvasView: UIGestureRecognizerDelegate {
    /// The drawing pan wins over the scroll view's pan, so a one-finger drag
    /// with the rect tool draws instead of scrolling.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }



    /// Two fingers always go to the scroll view; a one-finger pan draws only
    /// with the rect tool.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        let answer = gestureRecognizer is UIPanGestureRecognizer ? tool.drags : tool == .text
        return answer
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        otherGestureRecognizer is UIPinchGestureRecognizer
    }
}
