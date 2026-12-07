import UIKit
import WebBridgeKit

/// Glyphs the icon library has no good match for, drawn as vectors at
/// runtime (no image asset, no emoji). Rendered as templates so the button's
/// tint colours them.
enum ScreenshotAnnotationGlyphs {
    /// A pixel grid: the checkerboard reads as "pixelate this area", which
    /// no icon in the library expresses — the layout-grid glyph that stood
    /// in for it looked like a dashboard.
    static func mosaicGlyph(side: CGFloat = 22, cells: Int = 4) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        let image = renderer.image { context in
            let cell = side / CGFloat(cells)
            for row in 0..<cells {
                for column in 0..<cells {
                    let even = (row + column) % 2 == 0
                    UIColor.black.withAlphaComponent(even ? 1 : 0.38).setFill()
                    context.fill(CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell))
                }
            }
        }
        return image.withRenderingMode(.alwaysTemplate)
    }

    /// One character drawn in the mark colour — the ball's glyph for the
    /// text tool.
    static func characterGlyph(_ character: String, color: UIColor) -> UIImage {
        let side: CGFloat = 26
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        return renderer.image { context in
            let font = ThemeTokens.Typography.headline.withSize(20)
            let size = (character as NSString).size(withAttributes: [.font: font])
            (character as NSString).draw(at: CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2),
                                         withAttributes: [.font: font, .foregroundColor: color])
        }
    }
}
