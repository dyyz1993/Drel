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
        /// One finger draws a rectangle; pinch zooms.
        case rect
        /// A tap places a text mark.
        case text
    }

    var tool: Tool = .rect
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
        super.init(frame: .zero)
        backgroundColor = ThemeTokens.Color.backgroundSecondary
        scrollView.delegate = self
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 5
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.bouncesZoom = true
        addSubview(scrollView)
        scrollView.addSubview(imageView)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        // One finger draws only with the rect tool; with two fingers the
        // scroll view pans/zooms as usual.
        pan.delegate = self
        addGestureRecognizer(pan)
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        addGestureRecognizer(tap)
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
        for mark in document.marks {
            switch mark {
            case .rect(let imageRect):
                let frame = CGRect(origin: toScreen(imageRect.origin),
                                   size: CGSize(width: imageRect.width * scale, height: imageRect.height * scale))
                let path = UIBezierPath(roundedRect: frame, cornerRadius: 2)
                path.lineWidth = 3
                path.lineJoinStyle = .round
                ThemeTokens.Color.error.setStroke()
                path.stroke()
            case .text(let text, let point):
                // Mark text is sized in image points and scales with the
                // image (and is flattened at that size on export), so it
                // must not follow the user's Dynamic Type setting.
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 16 * scale, weight: .semibold), // swiftlint:disable:this prefer_dynamic_type
                    .foregroundColor: ThemeTokens.Color.error
                ]
                let size = (text as NSString).size(withAttributes: attributes)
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
            guard tool == .rect, imageView.frame.contains(point) else { return }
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
                    document.append(.rect(rect))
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
    /// A one-finger pan draws only with the rect tool and only when it starts
    /// on the image; two fingers always go to the scroll view.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer is UIPanGestureRecognizer else { return true }
        return tool == .rect
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }
}
