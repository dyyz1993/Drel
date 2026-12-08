import UIKit
import WebBridgeKit

/// Two glass pills along the top of the editor: "取消" on the left, undo and
/// redo on the right. Nothing else lives up here — the tools are on the dock
/// and send is its last slot.
///
/// The bar spans the width so it lays out with the safe area, but it only
/// takes touches inside its pills: the picture underneath must stay tappable
/// right up to the top edge.
final class ScreenshotAnnotationTopBar: UIView {
    var onCancel: (() -> Void)?
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?

    static let topInset: CGFloat = 12
    static let pillHeight: CGFloat = 50
    static let height: CGFloat = topInset + pillHeight

    private let cancelButton = makeTextButton(L10n.tr("annotation.cancel"), identifier: "annotation.cancel")
    private let undoButton = makeIconButton(.undo, label: L10n.tr("annotation.undo"), identifier: "annotation.undo")
    private let redoButton = makeIconButton(.redo, label: L10n.tr("annotation.redo"), identifier: "annotation.redo")
    private let cancelPill = ScreenshotAnnotationGlassView(cornerRadius: 20)
    private let historyPill = ScreenshotAnnotationGlassView(cornerRadius: 20)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isAccessibilityElement = false

        cancelButton.addTarget(self, action: #selector(tapCancel), for: .touchUpInside)
        undoButton.addTarget(self, action: #selector(tapUndo), for: .touchUpInside)
        redoButton.addTarget(self, action: #selector(tapRedo), for: .touchUpInside)

        cancelPill.addSubview(cancelButton)
        let history = UIStackView(arrangedSubviews: [undoButton, redoButton])
        history.axis = .horizontal
        history.spacing = 0
        historyPill.addSubview(history)
        [cancelPill, historyPill].forEach(addSubview)

        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        history.translatesAutoresizingMaskIntoConstraints = false
        cancelPill.translatesAutoresizingMaskIntoConstraints = false
        historyPill.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            cancelButton.topAnchor.constraint(equalTo: cancelPill.topAnchor, constant: 5),
            cancelButton.bottomAnchor.constraint(equalTo: cancelPill.bottomAnchor, constant: -5),
            cancelButton.leadingAnchor.constraint(equalTo: cancelPill.leadingAnchor, constant: 5),
            cancelButton.trailingAnchor.constraint(equalTo: cancelPill.trailingAnchor, constant: -5),
            cancelButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            cancelButton.heightAnchor.constraint(equalToConstant: 40),
            history.topAnchor.constraint(equalTo: historyPill.topAnchor, constant: 5),
            history.bottomAnchor.constraint(equalTo: historyPill.bottomAnchor, constant: -5),
            history.leadingAnchor.constraint(equalTo: historyPill.leadingAnchor, constant: 5),
            history.trailingAnchor.constraint(equalTo: historyPill.trailingAnchor, constant: -5),
            cancelPill.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            cancelPill.topAnchor.constraint(equalTo: topAnchor, constant: Self.topInset),
            cancelPill.heightAnchor.constraint(equalToConstant: Self.pillHeight),
            historyPill.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            historyPill.topAnchor.constraint(equalTo: topAnchor, constant: Self.topInset),
            historyPill.heightAnchor.constraint(equalToConstant: Self.pillHeight),
            heightAnchor.constraint(equalToConstant: Self.height)
        ])
        update(canUndo: false, canRedo: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        cancelPill.frame.contains(point) || historyPill.frame.contains(point)
    }

    func update(canUndo: Bool, canRedo: Bool) {
        for (button, enabled) in [(undoButton, canUndo), (redoButton, canRedo)] {
            button.isEnabled = enabled
            button.alpha = enabled ? 1 : 0.32
        }
    }

    @objc private func tapCancel() { onCancel?() }
    @objc private func tapUndo() { onUndo?() }
    @objc private func tapRedo() { onRedo?() }
}

private func makeTextButton(_ title: String, identifier: String) -> UIButton {
    let button = HighlightButton(type: .custom)
    button.setTitle(title, for: .normal)
    button.setTitleColor(ThemeTokens.Color.textOnColor, for: .normal)
    button.setTitleColor(ThemeTokens.Color.textOnColor, for: .disabled)
    button.titleLabel?.font = UIFont.systemFont(ofSize: 16, weight: .bold)
    button.contentEdgeInsets = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
    button.accessibilityLabel = title
    button.accessibilityIdentifier = identifier
    return button
}

private func makeIconButton(_ icon: LucideIcon, label: String, identifier: String) -> UIButton {
    let button = HighlightButton(type: .custom)
    button.setImage(icon.templateImage(), for: .normal)
    button.tintColor = ThemeTokens.Color.textOnColor
    button.accessibilityLabel = label
    button.accessibilityIdentifier = identifier
    button.widthAnchor.constraint(equalToConstant: 44).isActive = true
    button.heightAnchor.constraint(equalToConstant: 40).isActive = true
    return button
}

/// A transparent button that lightens while pressed (`.ib:active`).
private final class HighlightButton: UIButton {
    override var isHighlighted: Bool {
        didSet {
            backgroundColor = isHighlighted ? UIColor.white.withAlphaComponent(0.18) : .clear
            transform = isHighlighted ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 15
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        adjustsImageWhenHighlighted = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
