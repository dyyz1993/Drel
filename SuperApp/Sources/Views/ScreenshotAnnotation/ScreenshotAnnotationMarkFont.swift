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
