import UIKit
import WebBridgeKit

/// The editor's bottom bar: cancel, undo, clear, the two tools, and send.
/// Each button is one tap; the chosen tool stays selected so marks can be
/// drawn one after another without re-selecting it.
final class ScreenshotAnnotationToolbar: UIView {
    var onCancel: (() -> Void)?
    var onUndo: (() -> Void)?
    var onClear: (() -> Void)?
    var onSend: (() -> Void)?
    var onToolChange: ((ScreenshotAnnotationCanvasView.Tool) -> Void)?

    private let cancelButton = makeButton(title: "取消", identifier: "annotation.cancel")
    private let undoButton = makeIconButton(LucideIcon.arrowLeft, "撤销", identifier: "annotation.undo")
    private let clearButton = makeIconButton(LucideIcon.trash, "清空", identifier: "annotation.clear")
    private let rectButton = makeToolButton(title: "框选", icon: LucideIcon.scan, identifier: "annotation.tool.rect")
    private let textButton = makeToolButton(title: "文字", icon: LucideIcon.squarePencil, identifier: "annotation.tool.text")
    /// Lucide has no pixelation icon; the system grid glyph reads as "blocks"
    /// and needs no bundled asset.
    private let mosaicButton = makeToolButton(title: "马赛克", systemImage: "square.grid.3x3", identifier: "annotation.tool.mosaic")
    private let sendButton = UIButton(type: .system)

    private var tool: ScreenshotAnnotationCanvasView.Tool = .rect

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = ThemeTokens.Color.cardBackground
        let stack = UIStackView(arrangedSubviews: [cancelButton, undoButton, clearButton, spacer(), rectButton, mosaicButton, textButton, sendButton])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = ThemeTokens.Spacing.sm
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        sendButton.setTitle("发送", for: .normal)
        sendButton.titleLabel?.font = ThemeTokens.Typography.rowTitle
        sendButton.setTitleColor(ThemeTokens.Color.onPrimary, for: .normal)
        sendButton.contentEdgeInsets = UIEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)
        sendButton.layer.cornerRadius = ThemeTokens.CornerRadius.md
        sendButton.backgroundColor = ThemeTokens.Color.primary
        sendButton.accessibilityIdentifier = "annotation.send"
        // The bar sits at the bottom: its content stacks above the home
        // indicator, and the bar's own height is derived from that. The
        // controller pins the bar to the bottom edge, so the safe area is
        // applied exactly once, here.
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: ThemeTokens.Spacing.screenHorizontal),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -ThemeTokens.Spacing.screenHorizontal),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: ThemeTokens.Spacing.sm),
            stack.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -ThemeTokens.Spacing.sm),
            stack.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
        cancelButton.addTarget(self, action: #selector(cancel), for: .touchUpInside)
        undoButton.addTarget(self, action: #selector(undo), for: .touchUpInside)
        clearButton.addTarget(self, action: #selector(clear), for: .touchUpInside)
        rectButton.addTarget(self, action: #selector(selectRect), for: .touchUpInside)
        textButton.addTarget(self, action: #selector(selectText), for: .touchUpInside)
        mosaicButton.addTarget(self, action: #selector(selectMosaic), for: .touchUpInside)
        sendButton.addTarget(self, action: #selector(send), for: .touchUpInside)
        updateSelection()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func update(canUndo: Bool, canClear: Bool) {
        undoButton.isEnabled = canUndo
        clearButton.isEnabled = canClear
        undoButton.alpha = canUndo ? 1 : 0.35
        clearButton.alpha = canClear ? 1 : 0.35
    }

    func select(tool: ScreenshotAnnotationCanvasView.Tool) {
        self.tool = tool
        updateSelection()
    }

    private func updateSelection() {
        for (button, selected) in [(rectButton, tool == .rect), (mosaicButton, tool == .mosaic), (textButton, tool == .text)] {
            button.backgroundColor = selected ? ThemeTokens.Color.primarySoft : .clear
            button.tintColor = selected ? ThemeTokens.Color.primary : ThemeTokens.Color.textSecondary
            button.accessibilityTraits = selected ? [.button, .selected] : [.button]
        }
    }

    @objc private func cancel() { onCancel?() }
    @objc private func undo() { onUndo?() }
    @objc private func clear() { onClear?() }
    @objc private func send() { onSend?() }
    @objc private func selectRect() { select(tool: .rect); onToolChange?(.rect) }
    @objc private func selectText() { select(tool: .text); onToolChange?(.text) }
    @objc private func selectMosaic() { select(tool: .mosaic); onToolChange?(.mosaic) }
}

private func makeButton(title: String, identifier: String) -> UIButton {
    let button = UIButton(type: .system)
    button.setTitle(title, for: .normal)
    button.titleLabel?.font = ThemeTokens.Typography.rowTitle
    button.accessibilityIdentifier = identifier
    return button
}

private func makeIconButton(_ icon: LucideIcon, _ label: String, identifier: String) -> UIButton {
    let button = UIButton(type: .system)
    button.setImage(icon.templateImage(pointSize: 20), for: .normal)
    button.accessibilityLabel = label
    button.accessibilityIdentifier = identifier
    button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    return button
}

private func makeToolButton(title: String, icon: LucideIcon, identifier: String) -> UIButton {
    makeToolButton(title: title, image: icon.templateImage(pointSize: 18), identifier: identifier)
}

private func makeToolButton(title: String, systemImage: String, identifier: String) -> UIButton {
    let image = UIImage(systemName: systemImage, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular))
    return makeToolButton(title: title, image: image, identifier: identifier)
}

/// A tool button stacks its icon above a short title: three tools fit on one
/// row beside undo/clear/send on a 393 pt screen, so every tool is one tap
/// away and the user never has to scroll the bar.
private func makeToolButton(title: String, image: UIImage?, identifier: String) -> UIButton {
    let button = UIButton(type: .system)
    button.setImage(image, for: .normal)
    button.setTitle(title, for: .normal)
    button.titleLabel?.font = ThemeTokens.Typography.metadata
    button.tintColor = ThemeTokens.Color.textSecondary
    button.titleEdgeInsets = UIEdgeInsets(top: 26, left: -24, bottom: 0, right: 0)
    button.imageEdgeInsets = UIEdgeInsets(top: -6, left: 0, bottom: 0, right: -24)
    button.contentEdgeInsets = UIEdgeInsets(top: 10, left: 6, bottom: 8, right: 6)
    button.layer.cornerRadius = ThemeTokens.CornerRadius.md
    button.accessibilityIdentifier = identifier
    return button
}

private func spacer() -> UIView {
    let view = UIView()
    view.setContentHuggingPriority(.defaultLow, for: .horizontal)
    return view
}
