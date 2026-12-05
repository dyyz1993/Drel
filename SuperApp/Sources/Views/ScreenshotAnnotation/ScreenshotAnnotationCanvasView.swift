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

        /// Whether a one-finger drag draws (and so takes over the scroll
        /// view's pan) rather than panning the canvas.
        var drags: Bool { self == .rect || self == .mosaic }
    }

    var tool: Tool = .rect {
        // With a dragging tool (rect / mosaic) a one-finger drag draws, so the
        // scroll view's pan is off (the text tool does not drag, so panning is
        // fine there). Pinch-to-zoom is a separate recognizer and stays available.
        didSet { scrollView.panGestureRecognizer.isEnabled = !tool.drags }
    }
    /// The user tapped a spot with the text tool; the canvas expects
    /// `commitText(_:)` or `cancelText()` next.
    var onTextRequested: ((CGPoint) -> Void)?
    var onDocumentChanged: (() -> Void)?

    private(set) var document = ScreenshotAnnotationDocument()

    let scrollView = UIScrollView()
    private let imageView = UIImageView()
    private var drafting: CGRect?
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
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 5
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.bouncesZoom = true
        addSubview(scrollView)
        scrollView.addSubview(imageView)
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

    override func layoutSubviews() {
        super.layoutSubviews()
        scrollView.frame = bounds
        layoutImage()
    }

    /// Sizes the content so the image fits the canvas at zoom 1 and fills it
    /// edge to edge when zoomed in.
    private func layoutImage() {
        guard let image, bounds.width > 0, bounds.height > 0 else { return }
        let ratio = min(bounds.width / image.size.width, bounds.height / image.size.height)
        fittedScale = ratio
        let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        imageView.frame = CGRect(origin: .zero, size: size)
        scrollView.contentSize = size
        centerContent()
        setNeedsDisplay()
    }

    private func centerContent() {
        let horizontal = max(0, (bounds.width - scrollView.contentSize.width * scrollView.zoomScale) / 2)
        let vertical = max(0, (bounds.height - scrollView.contentSize.height * scrollView.zoomScale) / 2)
        scrollView.contentInset = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerContent()
        setNeedsDisplay()
    }

    // MARK: - Marks

    func undo() {
        document.undo()
        drafting = nil
        setNeedsDisplay()
        onDocumentChanged?()
    }

    func removeAll() {
        document.removeAll()
        drafting = nil
        setNeedsDisplay()
        onDocumentChanged?()
    }

    func commitText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let point = pendingTextPoint else { return }
        document.append(.text(trimmed, point))
        pendingTextPoint = nil
        setNeedsDisplay()
        onDocumentChanged?()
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

    override func draw(_ rect: CGRect) {
        // Marks are drawn in the canvas's own coordinate space, mapped from
        // image points, so they scroll and zoom with the image.
        let scale = fittedScale * scrollView.zoomScale
        let origin = CGPoint(x: scrollView.contentInset.left - scrollView.contentOffset.x,
                             y: scrollView.contentInset.top - scrollView.contentOffset.y)
        func toScreen(_ point: CGPoint) -> CGPoint {
            CGPoint(x: point.x * scale + origin.x, y: point.y * scale + origin.y)
        }
        // Mosaic marks read the source pixels, so they are drawn first and
        // the vector marks on top of them.
        for mark in document.marks {
            guard case .mosaic(let imageRect) = mark else { continue }
            guard let image, let tile = ScreenshotAnnotationMosaic.render(image: image, imageRect: imageRect) else { continue }
            let covered = ScreenshotAnnotationMosaic.coveredRect(for: imageRect, image: image)
            let frame = CGRect(origin: toScreen(covered.origin),
                               size: CGSize(width: covered.width * scale, height: covered.height * scale))
            UIImage(cgImage: tile).draw(in: frame)
        }
        for mark in document.marks {
            switch mark {
            case .mosaic:
                continue
            case .rect(let imageRect):
                let frame = CGRect(origin: toScreen(imageRect.origin),
                                   size: CGSize(width: imageRect.width * scale, height: imageRect.height * scale))
                let path = UIBezierPath(roundedRect: frame, cornerRadius: 2)
                path.lineWidth = 3
                path.lineJoinStyle = .round
                ThemeTokens.Color.error.setStroke()
                path.stroke()
            case .text(let text, let point):
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: ScreenshotAnnotationMarkFont.font(scale: scale),
                    .foregroundColor: ThemeTokens.Color.error
                ]
                let size = ScreenshotAnnotationMarkFont.size(of: text, scale: scale)
                let box = CGRect(x: toScreen(point).x - 3 * scale, y: toScreen(point).y - 2 * scale,
                                 width: size.width + 6 * scale, height: size.height + 4 * scale)
                ThemeTokens.Color.errorSoft.setFill()
                UIBezierPath(roundedRect: box, cornerRadius: 3 * scale).fill()
                (text as NSString).draw(at: toScreen(point), withAttributes: attributes)
            }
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
            path.lineWidth = 3
            ThemeTokens.Color.error.setStroke()
            path.stroke()
        }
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
            drafting = CGRect(origin: toImage(point), size: .zero)
        case .changed:
            guard let start = drafting?.origin else { return }
            drafting = CGRect(origin: start, size: .zero).union(CGRect(origin: toImage(point), size: .zero))
            setNeedsDisplay()
        case .ended, .cancelled:
            if let rect = drafting?.standardized {
                let screen = CGRect(origin: .zero, size: CGSize(width: rect.width * fittedScale * scrollView.zoomScale,
                                                                 height: rect.height * fittedScale * scrollView.zoomScale))
                if screen.width >= 6, screen.height >= 6 {
                    document.append(tool == .mosaic ? .mosaic(rect) : .rect(rect))
                    onDocumentChanged?()
                }
            }
            drafting = nil
            setNeedsDisplay()
        default:
            break
        }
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
