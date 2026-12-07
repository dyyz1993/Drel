import UIKit
import WebBridgeKit

/// Fixed chrome along the top of the editor: back on the left, the history
/// controls in the middle, send on the right. Undo and redo use the U-turn
/// arrows every editor uses — the straight arrows they replaced read as
/// "navigate" and were easy to miss.
final class ScreenshotAnnotationTopBar: UIView {
    var onCancel: (() -> Void)?
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?
    var onClear: (() -> Void)?
    var onSend: (() -> Void)?

    private let cancelButton = makeBackButton(identifier: "annotation.cancel")
    private let undoButton = makeIconButton(symbol: "arrow.uturn.backward", label: "撤销", identifier: "annotation.undo")
    private let redoButton = makeIconButton(symbol: "arrow.uturn.forward", label: "重做", identifier: "annotation.redo")
    private let clearButton = makeIconButton(LucideIcon.trash, label: "清空", identifier: "annotation.clear")
    private lazy var sendButton = makeSendButton(identifier: "annotation.send")

    static let height: CGFloat = 54

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = ThemeTokens.Color.cardBackground.withAlphaComponent(0.97)

        let history = UIStackView(arrangedSubviews: [undoButton, redoButton, clearButton])
        history.axis = .horizontal
        history.spacing = 2
        history.translatesAutoresizingMaskIntoConstraints = false

        let row = UIStackView(arrangedSubviews: [cancelButton, history, sendButton])
        row.axis = .horizontal
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: Self.height)
        ])

        cancelButton.addTarget(self, action: #selector(tapCancel), for: .touchUpInside)
        undoButton.addTarget(self, action: #selector(tapUndo), for: .touchUpInside)
        redoButton.addTarget(self, action: #selector(tapRedo), for: .touchUpInside)
        clearButton.addTarget(self, action: #selector(tapClear), for: .touchUpInside)
        sendButton.addTarget(self, action: #selector(tapSend), for: .touchUpInside)
        update(canUndo: false, canRedo: false, canClear: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        (sendButton as? GradientButton)?.refreshColors()
    }

    func update(canUndo: Bool, canRedo: Bool, canClear: Bool) {
        for (button, enabled) in [(undoButton, canUndo), (redoButton, canRedo), (clearButton, canClear)] {
            button.isEnabled = enabled
            button.alpha = enabled ? 1 : 0.3
        }
    }

    @objc private func tapCancel() { onCancel?() }
    @objc private func tapUndo() { onUndo?() }
    @objc private func tapRedo() { onRedo?() }
    @objc private func tapClear() { onClear?() }
    @objc private func tapSend() { onSend?() }
}

private func makeBackButton(identifier: String) -> UIButton {
    let button = UIButton(type: .system)
    let configuration = UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
    button.setImage(UIImage(systemName: "chevron.left", withConfiguration: configuration), for: .normal)
    button.setTitle("返回", for: .normal)
    button.titleLabel?.font = ThemeTokens.Typography.rowTitle
    button.tintColor = ThemeTokens.Color.primary
    button.setTitleColor(ThemeTokens.Color.primary, for: .normal)
    button.accessibilityLabel = "返回"
    button.accessibilityIdentifier = identifier
    button.widthAnchor.constraint(greaterThanOrEqualToConstant: 72).isActive = true
    return button
}

private func makeIconButton(symbol: String, label: String, identifier: String) -> UIButton {
    let configuration = UIImage.SymbolConfiguration(pointSize: 20, weight: .bold)
    let image = UIImage(systemName: symbol, withConfiguration: configuration)?.withRenderingMode(.alwaysTemplate)
    return makeIconButton(image, label: label, identifier: identifier)
}

private func makeIconButton(_ icon: LucideIcon, label: String, identifier: String) -> UIButton {
    makeIconButton(icon.templateImage(pointSize: 20, weight: .bold), label: label, identifier: identifier)
}

private func makeIconButton(_ image: UIImage?, label: String, identifier: String) -> UIButton {
    let button = UIButton(type: .system)
    button.setImage(image, for: .normal)
    button.tintColor = ThemeTokens.Color.text
    button.accessibilityLabel = label
    button.accessibilityIdentifier = identifier
    button.widthAnchor.constraint(equalToConstant: 44).isActive = true
    button.heightAnchor.constraint(equalToConstant: 44).isActive = true
    return button
}

private func makeSendButton(identifier: String) -> UIButton {
    let button = GradientButton()
    button.setTitle("发送", for: .normal)
    button.titleLabel?.font = ThemeTokens.Typography.headline
    button.setTitleColor(ThemeTokens.Color.textOnColor, for: .normal)
    button.contentEdgeInsets = UIEdgeInsets(top: 8, left: 18, bottom: 8, right: 18)
    button.layer.cornerRadius = 18
    button.layer.masksToBounds = true
    button.accessibilityIdentifier = identifier
    button.widthAnchor.constraint(greaterThanOrEqualToConstant: 76).isActive = true
    button.heightAnchor.constraint(equalToConstant: 36).isActive = true
    return button
}

/// A button with the brand gradient behind its title. The gradient is sized
/// in the button's own `layoutSubviews`: the parent bar lays out before the
/// stack has sized the button, so a gradient sized there stayed 0×0 and the
/// white title sat invisible on the white bar.
private final class GradientButton: UIButton {
    private let gradient = CAGradientLayer()

    init() {
        super.init(frame: .zero)
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        refreshColors()
        layer.insertSublayer(gradient, at: 0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        gradient.frame = bounds
    }

    func refreshColors() {
        gradient.colors = [ThemeTokens.Gradients.brand.start.cgColor, ThemeTokens.Gradients.brand.end.cgColor]
    }
}
