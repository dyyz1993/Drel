import UIKit
import WebBridgeKit

/// A floating, draggable pill with the annotation tools. A drag from anywhere
/// on the pill moves it; a still tap activates the touched button, so the
/// toolbar never has to cover the exact pixel being annotated — park it on
/// the side and draw in the corner.
///
/// Layout: row one holds the four drawing tools plus the brush-width cycler;
/// row two holds the actions (back, undo, redo, clear, send). Nine controls
/// would not fit one row on a 393 pt screen.
final class ScreenshotAnnotationToolbar: UIView {
    var onCancel: (() -> Void)?
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?
    var onClear: (() -> Void)?
    var onSend: (() -> Void)?
    var onToolChange: ((ScreenshotAnnotationCanvasView.Tool) -> Void)?
    var onBrushWidthChange: ((CGFloat) -> Void)?

    private(set) var tool: ScreenshotAnnotationCanvasView.Tool = .rect
    private(set) var brushWidth: CGFloat = ScreenshotAnnotationCanvasView.brushWidthPresets[1]

    private let cancelButton = makeActionButton(LucideIcon.chevronLeft, "返回", identifier: "annotation.cancel")
    private let undoButton = makeActionButton(LucideIcon.arrowLeft, "撤销", identifier: "annotation.undo")
    private let redoButton = makeActionButton(LucideIcon.arrowRight, "重做", identifier: "annotation.redo")
    private let clearButton = makeActionButton(LucideIcon.trash, "清空", identifier: "annotation.clear")
    private let sendButton = makeSendButton(identifier: "annotation.send")
    private let rectButton = makeToolButton(LucideIcon.scan, "框选", identifier: "annotation.tool.rect")
    private let brushButton = makeToolButton(lucideId: "pencil", "画笔", identifier: "annotation.tool.brush")
    private let mosaicButton = makeToolButton(lucideId: "layout-grid", "马赛克", identifier: "annotation.tool.mosaic")
    private let textButton = makeToolButton(LucideIcon.squarePencil, "文字", identifier: "annotation.tool.text")
    /// Cycles the brush width; the dot on it shows the current size.
    private let widthButton = UIButton(type: .system)

    private var widthIndex = 1

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = ThemeTokens.Color.cardBackground
        layer.cornerRadius = 16
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.22
        layer.shadowRadius = 8
        layer.shadowOffset = CGSize(width: 0, height: 2)

        configureWidthButton()
        let tools = UIStackView(arrangedSubviews: [mosaicButton, brushButton, rectButton, textButton, widthButton])
        let actions = UIStackView(arrangedSubviews: [cancelButton, undoButton, redoButton, clearButton, sendButton])
        for stack in [tools, actions] {
            stack.axis = .horizontal
            stack.alignment = .center
            stack.distribution = .equalSpacing
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
        }
        NSLayoutConstraint.activate([
            tools.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            tools.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            tools.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            actions.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            actions.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            actions.topAnchor.constraint(equalTo: tools.bottomAnchor, constant: 4),
            actions.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
        ])

        cancelButton.addTarget(self, action: #selector(tapCancel), for: .touchUpInside)
        undoButton.addTarget(self, action: #selector(tapUndo), for: .touchUpInside)
        redoButton.addTarget(self, action: #selector(tapRedo), for: .touchUpInside)
        clearButton.addTarget(self, action: #selector(tapClear), for: .touchUpInside)
        sendButton.addTarget(self, action: #selector(tapSend), for: .touchUpInside)
        rectButton.addTarget(self, action: #selector(tapRect), for: .touchUpInside)
        brushButton.addTarget(self, action: #selector(tapBrush), for: .touchUpInside)
        mosaicButton.addTarget(self, action: #selector(tapMosaic), for: .touchUpInside)
        textButton.addTarget(self, action: #selector(tapText), for: .touchUpInside)
        widthButton.addTarget(self, action: #selector(tapWidth), for: .touchUpInside)

        let drag = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
        addGestureRecognizer(drag)
        select(tool: .rect)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func update(canUndo: Bool, canRedo: Bool, canClear: Bool) {
        for (button, enabled) in [(undoButton, canUndo), (redoButton, canRedo), (clearButton, canClear)] {
            button.isEnabled = enabled
            button.alpha = enabled ? 1 : 0.35
        }
    }

    func select(tool: ScreenshotAnnotationCanvasView.Tool) {
        self.tool = tool
        updateSelection()
    }

    func setBrushWidth(_ width: CGFloat) {
        brushWidth = width
        if let index = ScreenshotAnnotationCanvasView.brushWidthPresets.firstIndex(of: width) { widthIndex = index }
        refreshWidthDot()
    }

    private func configureWidthButton() {
        widthButton.accessibilityIdentifier = "annotation.brushWidth"
        widthButton.accessibilityLabel = "笔触"
        widthButton.tintColor = ThemeTokens.Color.textSecondary
        widthButton.layer.cornerRadius = ThemeTokens.CornerRadius.md
        refreshWidthDot()
    }

    private func refreshWidthDot() {
        let diameter = brushWidth * 2.4
        let size = CGSize(width: 34, height: 34)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { context in
            let dot = CGRect(x: (size.width - diameter) / 2, y: (size.height - diameter) / 2,
                             width: diameter, height: diameter)
            ThemeTokens.Color.error.setFill()
            context.fill(dot)
        }
        widthButton.setImage(image.withRenderingMode(.alwaysOriginal), for: .normal)
        widthButton.accessibilityValue = "宽度 \(Int(brushWidth))"
    }

    private func updateSelection() {
        let selected = [rectButton: tool == .rect, brushButton: tool == .brush,
                        mosaicButton: tool == .mosaic, textButton: tool == .text]
        for (button, isSelected) in selected {
            button.backgroundColor = isSelected ? ThemeTokens.Color.primarySoft : .clear
            button.tintColor = isSelected ? ThemeTokens.Color.primary : ThemeTokens.Color.textSecondary
            button.accessibilityTraits = isSelected ? [.button, .selected] : [.button]
        }
    }

    @objc private func tapCancel() { onCancel?() }
    @objc private func tapUndo() { onUndo?() }
    @objc private func tapRedo() { onRedo?() }
    @objc private func tapClear() { onClear?() }
    @objc private func tapSend() { onSend?() }
    @objc private func tapRect() { select(tool: .rect); onToolChange?(.rect) }
    @objc private func tapBrush() { select(tool: .brush); onToolChange?(.brush) }
    @objc private func tapMosaic() { select(tool: .mosaic); onToolChange?(.mosaic) }
    @objc private func tapText() { select(tool: .text); onToolChange?(.text) }
    @objc private func tapWidth() {
        widthIndex = (widthIndex + 1) % ScreenshotAnnotationCanvasView.brushWidthPresets.count
        brushWidth = ScreenshotAnnotationCanvasView.brushWidthPresets[widthIndex]
        onBrushWidthChange?(brushWidth)
        refreshWidthDot()
    }

    /// Moves the pill with the finger, clamped so it never leaves the canvas.
    @objc private func drag(_ recognizer: UIPanGestureRecognizer) {
        let translation = recognizer.translation(in: self)
        guard translation != .zero else { return }
        recognizer.setTranslation(.zero, in: self)
        center = CGPoint(x: center.x + translation.x, y: center.y + translation.y)
        guard let superview = superview else { return }
        let bounds = superview.bounds.insetBy(dx: 48, dy: 48)
        center = CGPoint(x: min(max(center.x, bounds.minX), bounds.maxX),
                         y: min(max(center.y, bounds.minY), bounds.maxY))
    }
}

private func makeActionButton(_ icon: LucideIcon, _ label: String, identifier: String) -> UIButton {
    let button = UIButton(type: .system)
    button.setImage(icon.templateImage(pointSize: 20), for: .normal)
    button.accessibilityLabel = label
    button.accessibilityIdentifier = identifier
    button.widthAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
    return button
}

private func makeToolButton(_ icon: LucideIcon, _ label: String, identifier: String) -> UIButton {
    makeToolButton(image: icon.templateImage(pointSize: 18), label: label, identifier: identifier)
}

private func makeToolButton(lucideId: String, _ label: String, identifier: String) -> UIButton {
    makeToolButton(image: UIImage(lucideId: lucideId)?.withRenderingMode(.alwaysTemplate),
                   label: label, identifier: identifier)
}

private func makeToolButton(image: UIImage?, label: String, identifier: String) -> UIButton {
    let button = UIButton(type: .system)
    button.setImage(image, for: .normal)
    button.tintColor = ThemeTokens.Color.textSecondary
    button.accessibilityLabel = label
    button.accessibilityIdentifier = identifier
    button.accessibilityHint = label
    button.widthAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
    return button
}

private func makeSendButton(identifier: String) -> UIButton {
    let button = UIButton(type: .system)
    button.setTitle("发送", for: .normal)
    button.titleLabel?.font = ThemeTokens.Typography.rowTitle
    button.setTitleColor(ThemeTokens.Color.onPrimary, for: .normal)
    button.contentEdgeInsets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
    button.layer.cornerRadius = ThemeTokens.CornerRadius.md
    button.backgroundColor = ThemeTokens.Color.primary
    button.accessibilityIdentifier = identifier
    return button
}
