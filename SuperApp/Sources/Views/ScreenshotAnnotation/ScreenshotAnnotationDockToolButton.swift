import UIKit
import WebBridgeKit

/// One tool slot: a 24 pt line icon over a 9 pt label, or — for the number
/// tool — the number itself. The selected slot is the accent blue.
final class ScreenshotAnnotationDockToolButton: UIButton {
    var identifier = "" {
        didSet { accessibilityIdentifier = identifier }
    }
    var labelText = "" {
        didSet { label.text = labelText; accessibilityLabel = labelText }
    }
    var icon: UIImage? {
        didSet { iconView.image = icon; setNeedsLayout() }
    }
    /// Replaces the icon when set (the number tool shows the next number).
    var badge: String? {
        didSet { badgeLabel.text = badge; iconView.isHidden = badge != nil; badgeLabel.isHidden = badge == nil; setNeedsLayout() }
    }
    var showsLabel = true {
        didSet { label.isHidden = !showsLabel; setNeedsLayout() }
    }
    /// Permanent solid fill for a primary action slot (the green confirm
    /// button): keeps the highlight sheen without marking the slot selected.
    var fillColor: UIColor? {
        didSet { refresh() }
    }

    private let iconView = UIImageView()
    private let badgeLabel = UILabel()
    private let label = UILabel()
    private let selectionLayer = CALayer()
    private let highlightLayer = CALayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        layer.cornerRadius = 16
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        layer.insertSublayer(selectionLayer, at: 0)
        highlightLayer.backgroundColor = UIColor.white.withAlphaComponent(0.3).cgColor
        highlightLayer.isHidden = true
        layer.addSublayer(highlightLayer)
        iconView.contentMode = .scaleAspectFit
        iconView.tintColor = ThemeTokens.Color.textOnColor
        badgeLabel.font = ScreenshotAnnotationChromeFont.dockBadge
        badgeLabel.textColor = ThemeTokens.Color.textOnColor
        badgeLabel.textAlignment = .center
        badgeLabel.isHidden = true
        label.font = ScreenshotAnnotationChromeFont.dockLabel
        label.textColor = UIColor.white.withAlphaComponent(0.86)
        label.textAlignment = .center
        isAccessibilityElement = true
        accessibilityTraits = [.button]
        [iconView, badgeLabel, label].forEach { $0.isUserInteractionEnabled = false; addSubview($0) }
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func configure(icon: UIImage?, text: String, identifier: String) {
        self.identifier = identifier
        labelText = text
        self.icon = icon
    }

    override var isSelected: Bool {
        didSet { refresh() }
    }

    override var isHighlighted: Bool {
        didSet { transform = isHighlighted ? CGAffineTransform(scaleX: 0.93, y: 0.93) : .identity }
    }

    private func refresh() {
        if let fillColor {
            selectionLayer.backgroundColor = fillColor.cgColor
            highlightLayer.isHidden = false
            label.textColor = ThemeTokens.Color.textOnColor
        } else {
            selectionLayer.backgroundColor = isSelected ? ThemeTokens.Color.annotationAccent.withAlphaComponent(0.92).cgColor : nil
            highlightLayer.isHidden = !isSelected
            label.textColor = UIColor.white.withAlphaComponent(0.86)
        }
        accessibilityTraits = isSelected ? [.button, .selected] : [.button]
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        selectionLayer.frame = bounds
        highlightLayer.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 1)
        let iconSide: CGFloat = 24
        if showsLabel {
            let blockHeight: CGFloat = iconSide + 3 + 11
            let top = (bounds.height - blockHeight) / 2
            iconView.frame = CGRect(x: (bounds.width - iconSide) / 2, y: top, width: iconSide, height: iconSide)
            badgeLabel.frame = CGRect(x: 0, y: top - 2, width: bounds.width, height: iconSide + 4)
            label.frame = CGRect(x: 0, y: top + iconSide + 3, width: bounds.width, height: 11)
        } else {
            iconView.frame = CGRect(x: (bounds.width - iconSide) / 2, y: (bounds.height - iconSide) / 2, width: iconSide, height: iconSide)
            badgeLabel.frame = iconView.frame.insetBy(dx: -8, dy: -4)
            label.frame = .zero
        }
    }
}
