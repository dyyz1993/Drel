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

/// The editor's chrome type: the number in a marker and in the dock's slot,
/// the label under a tool's glyph, the top bar's titles, the toast and the
/// zoom pill. Each sits in a fixed-size circle or pill, so none follows
/// Dynamic Type; the sizes and weights are the approved prototype's CSS. This
/// is the one place they are defined — the design lint's list of font owners
/// is by file name, which is why it lives next to the mark font rather than
/// in a file of its own. Everything else in the editor uses a token directly.
enum ScreenshotAnnotationChromeFont {
    static let markerNumber = UIFont.systemFont(ofSize: 13, weight: .heavy)
    static let dockBadge = UIFont.systemFont(ofSize: 19, weight: .heavy)
    static let dockLabel = UIFont.systemFont(ofSize: 9, weight: .bold)
    static let barTitle = UIFont.systemFont(ofSize: 16, weight: .bold)
    static let toast = UIFont.systemFont(ofSize: 13, weight: .semibold)
    static let zoomPill = UIFont.systemFont(ofSize: 12, weight: .heavy)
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
