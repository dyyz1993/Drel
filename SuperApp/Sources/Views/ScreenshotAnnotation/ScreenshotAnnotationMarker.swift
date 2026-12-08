import UIKit
import WebBridgeKit

/// The one way a numbered marker is drawn: a red circle with the number in
/// white. On the canvas it keeps a fixed 30 pt whatever the zoom (only its
/// position follows the picture); in the export it is 30 image points. The
/// note the user typed for the number is never drawn here.
///
/// The font does not follow Dynamic Type on purpose: the number has to sit
/// inside a fixed circle, and the export must not reflow.
enum ScreenshotAnnotationMarkers {
    static let numberFont = UIFont.systemFont(ofSize: 16, weight: .heavy)
    /// A tap this close to a marker's centre counts as hitting it.
    static let hitRadius: CGFloat = 22
    /// How far a finger has to travel before a touch on a marker becomes a
    /// drag rather than a tap.
    static let dragThreshold: CGFloat = 6

    static func draw(_ index: Int, at centre: CGPoint, diameter: CGFloat, selected: Bool, in context: CGContext) {
        let radius = diameter / 2
        let circle = CGRect(x: centre.x - radius, y: centre.y - radius, width: diameter, height: diameter)
        context.saveGState()
        // The circle casts the drop shadow; the rings around it must not.
        context.setShadow(offset: CGSize(width: 0, height: 2), blur: selected ? 8 : 6,
                          color: UIColor.black.withAlphaComponent(selected ? 0.4 : 0.35).cgColor)
        ThemeTokens.Color.annotationMark.setFill()
        context.fillEllipse(in: circle)
        context.setShadow(offset: .zero, blur: 0, color: nil)
        if selected {
            // `box-shadow: 0 0 0 3px gold, 0 0 0 6px gold/30%`: a solid gold
            // ring right outside the circle, then a translucent halo.
            ring(around: circle, width: 3, color: ThemeTokens.Color.annotationSelection, in: context)
            ring(around: circle.insetBy(dx: -3, dy: -3), width: 3,
                 color: ThemeTokens.Color.annotationSelection.withAlphaComponent(0.3), in: context)
        } else {
            ring(around: circle, width: 3, color: ThemeTokens.Color.annotationMark.withAlphaComponent(0.3), in: context)
        }
        let number = String(index) as NSString
        let size = number.size(withAttributes: [.font: numberFont])
        number.draw(at: CGPoint(x: centre.x - size.width / 2, y: centre.y - numberFont.lineHeight / 2),
                    withAttributes: [.font: numberFont, .foregroundColor: ThemeTokens.Color.textOnColor])
        context.restoreGState()
    }

    /// Strokes a band of `width` lying entirely outside `circle`.
    private static func ring(around circle: CGRect, width: CGFloat, color: UIColor, in context: CGContext) {
        color.setStroke()
        context.setLineWidth(width)
        context.strokeEllipse(in: circle.insetBy(dx: -width / 2, dy: -width / 2))
    }
}

/// The red number circle at the left of the note field, drawn with the same
/// marker renderer so the field and the picture agree.
final class ScreenshotAnnotationMarkerBadgeView: UIView {
    var index = 1 { didSet { setNeedsDisplay() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        accessibilityIdentifier = "annotation.note.badge"
        isAccessibilityElement = true
        accessibilityTraits = [.staticText]
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func draw(_ rect: CGRect) {
        accessibilityLabel = L10n.tr("annotation.note.badge", index)
        ScreenshotAnnotationMarkers.draw(index, at: CGPoint(x: bounds.midX, y: bounds.midY),
                                         diameter: ScreenshotAnnotation.markerDiameter,
                                         selected: false, in: UIGraphicsGetCurrentContext()!)
    }
}
