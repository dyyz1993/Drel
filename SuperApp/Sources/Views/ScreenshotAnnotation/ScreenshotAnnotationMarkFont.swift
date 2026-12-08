import UIKit
import WebBridgeKit

/// The one font used for text marks, in image points. Derived from the body
/// typography token so the size comes from the design system, then scaled
/// with the image instead of Dynamic Type.
enum ScreenshotAnnotationMarkFont {
    private static let baseSize: CGFloat = {
        let font = ThemeTokens.Typography.body
        return font.pointSize > 0 ? font.pointSize : 15
    }()

    static func font(scale: CGFloat) -> UIFont {
        UIFont.systemFont(ofSize: baseSize * scale, weight: .semibold)
    }

    static func size(of text: String, scale: CGFloat) -> CGSize {
        (text as NSString).size(withAttributes: [.font: font(scale: scale)])
    }
}

/// The one way a text mark is drawn — on screen (canvas) and in the
/// flattened export (renderer) alike. Plain glyphs with a thin halo; the
/// tinted backing box it used to get read as a highlighter and hid the
/// screenshot under it. Two copies of this code once drifted apart (the
/// box survived in the export after it was removed from the canvas).
enum ScreenshotAnnotationMarkText {
    /// `.strokeWidth` is a percentage of the font size: 8 % of the 15 pt
    /// mark font is a 1.2 pt halo, in proportion at any zoom.
    private static let haloWidth: CGFloat = 8

    static func draw(_ text: String, at point: CGPoint, scale: CGFloat) {
        let font = ScreenshotAnnotationMarkFont.font(scale: scale)
        let lineAdvance = font.lineHeight
        let halo: [NSAttributedString.Key: Any] = [
            .font: font,
            .strokeColor: ThemeTokens.Color.textOnColor,
            .strokeWidth: haloWidth,
            .foregroundColor: ThemeTokens.Color.textOnColor
        ]
        let fill: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: ThemeTokens.Color.annotationMark
        ]
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            let origin = CGPoint(x: point.x, y: point.y + lineAdvance * CGFloat(index))
            (line as NSString).draw(at: origin, withAttributes: halo)
            (line as NSString).draw(at: origin, withAttributes: fill)
        }
    }
}
