import UIKit

extension UIButton {
    func setContentPadding(vertical: CGFloat, leading: CGFloat, trailing: CGFloat? = nil, imagePadding: CGFloat = 0) {
        let font = titleLabel?.font
        var style = UIButton.Configuration.plain()
        style.background = .clear()
        style.contentInsets = NSDirectionalEdgeInsets(
            top: vertical, leading: leading, bottom: vertical, trailing: trailing ?? leading
        )
        style.imagePadding = imagePadding
        style.titleLineBreakMode = titleLabel?.lineBreakMode ?? .byTruncatingTail
        // Leave titles and images on the button so state changes and later setTitle calls still apply.
        style.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var result = attributes
            result.font = font
            return result
        }
        configuration = style
    }
}
