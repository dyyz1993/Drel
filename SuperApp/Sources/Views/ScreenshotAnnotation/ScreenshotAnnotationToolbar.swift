import UIKit
import WebBridgeKit

/// The floating tool unit of the annotation editor: a brand-gradient ball
/// that shows the current tool, and one row of tools beside it. A drag from
/// anywhere on the unit moves it, so it never has to cover the pixel being
/// annotated; a tap on the ball folds the row away until it is needed again.
/// Back, undo, redo, clear and send live in the top bar
/// (`ScreenshotAnnotationTopBar`), not here.
final class ScreenshotAnnotationToolbar: UIView {
    var onToolChange: ((ScreenshotAnnotationCanvasView.Tool) -> Void)?
    var onBrushWidthChange: ((CGFloat) -> Void)?

    private(set) var tool: ScreenshotAnnotationCanvasView.Tool = .rect
    private(set) var brushWidth: CGFloat = ScreenshotAnnotationCanvasView.brushWidthPresets[1]
    private(set) var isExpanded = true

    private let tintLayer = CALayer()
    private let ballBackground = UIView()
    private let ball = UIButton(type: .custom)
    private let ballGradient = CAGradientLayer()
    private let palette = UIStackView()
    private let mosaicButton = makeToolButton(ScreenshotAnnotationGlyphs.mosaicGlyph(), "马赛克", identifier: "annotation.tool.mosaic")
    private let brushButton = makeToolButton(lucideId: "pencil", "画笔", identifier: "annotation.tool.brush")
    private let rectButton = makeToolButton(symbol: "rectangle.dashed", "框选", identifier: "annotation.tool.rect")
    private let textButton = makeTextToolButton(identifier: "annotation.tool.text")
    /// Cycles the brush width; the dot on it shows the current size.
    private let widthButton = UIButton(type: .system)

    private var widthIndex = 1
    private var expandedConstraints: [NSLayoutConstraint] = []
    private var collapsedConstraints: [NSLayoutConstraint] = []

    static let ballSide: CGFloat = 46
    static let toolSide: CGFloat = 44

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = ThemeTokens.Color.cardBackground
        layer.cornerRadius = Self.ballSide / 2 + 6
        layer.borderWidth = 1
        layer.borderColor = ThemeTokens.Color.gradientStart.withAlphaComponent(0.55).cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.45
        layer.shadowRadius = 14
        layer.shadowOffset = CGSize(width: 0, height: 6)

        // The vivid surface: the card colour under a brand tint (strong in
        // dark mode, none in light), both straight from the tokens. A layer,
        // not a view: a view's square corners showed outside the capsule.
        refreshTint()
        layer.insertSublayer(tintLayer, at: 0)
        configureBall()
        configureWidthButton()
        palette.axis = .horizontal
        palette.alignment = .center
        palette.spacing = 2
        palette.translatesAutoresizingMaskIntoConstraints = false
        [mosaicButton, brushButton, rectButton, textButton, widthButton].forEach(palette.addArrangedSubview)
        addSubview(palette)

        ballBackground.translatesAutoresizingMaskIntoConstraints = false
        ballBackground.backgroundColor = .clear
        ballBackground.layer.cornerRadius = Self.ballSide / 2
        ballBackground.layer.masksToBounds = true
        ballGradient.colors = Self.vividGradient
        ballGradient.startPoint = CGPoint(x: 0, y: 0)
        ballGradient.endPoint = CGPoint(x: 1, y: 1)
        ballBackground.layer.addSublayer(ballGradient)
        addSubview(ballBackground)
        ball.translatesAutoresizingMaskIntoConstraints = false
        addSubview(ball)
        expandedConstraints = [
            palette.leadingAnchor.constraint(equalTo: ball.trailingAnchor, constant: 4),
            palette.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8)
        ]
        collapsedConstraints = [
            trailingAnchor.constraint(equalTo: ball.trailingAnchor, constant: 6)
        ]
        NSLayoutConstraint.activate([
            ball.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            ball.centerYAnchor.constraint(equalTo: centerYAnchor),
            ball.widthAnchor.constraint(equalToConstant: Self.ballSide),
            ball.heightAnchor.constraint(equalToConstant: Self.ballSide),
            ballBackground.centerXAnchor.constraint(equalTo: ball.centerXAnchor),
            ballBackground.centerYAnchor.constraint(equalTo: ball.centerYAnchor),
            ballBackground.widthAnchor.constraint(equalToConstant: Self.ballSide),
            ballBackground.heightAnchor.constraint(equalToConstant: Self.ballSide),
            palette.centerYAnchor.constraint(equalTo: ball.centerYAnchor),
            topAnchor.constraint(equalTo: ball.topAnchor, constant: -6),
            bottomAnchor.constraint(equalTo: ball.bottomAnchor, constant: 6)
        ])
        NSLayoutConstraint.activate(expandedConstraints)

        ball.addTarget(self, action: #selector(tapBall), for: .touchUpInside)
        mosaicButton.addTarget(self, action: #selector(tapMosaic), for: .touchUpInside)
        brushButton.addTarget(self, action: #selector(tapBrush), for: .touchUpInside)
        rectButton.addTarget(self, action: #selector(tapRect), for: .touchUpInside)
        textButton.addTarget(self, action: #selector(tapText), for: .touchUpInside)
        widthButton.addTarget(self, action: #selector(tapWidth), for: .touchUpInside)

        let drag = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
        addGestureRecognizer(drag)
        select(tool: .rect)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        ballGradient.frame = ballBackground.bounds
        tintLayer.frame = bounds
        tintLayer.cornerRadius = layer.cornerRadius
        tintLayer.cornerCurve = .continuous
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        layer.borderColor = ThemeTokens.Color.gradientStart.withAlphaComponent(0.55).cgColor
        refreshTint()
        ballGradient.colors = Self.vividGradient
        refreshBall()
    }

    func select(tool: ScreenshotAnnotationCanvasView.Tool) {
        self.tool = tool
        updateSelection()
        refreshBall()
    }

    func setBrushWidth(_ width: CGFloat) {
        brushWidth = width
        if let index = ScreenshotAnnotationCanvasView.brushWidthPresets.firstIndex(of: width) { widthIndex = index }
        refreshWidthDot()
    }

    /// Folds the tool row into the ball (and back). The ball stays where the
    /// user parked it; only the row's width comes and goes. The unit's frame
    /// is placed by hand (it is dragged), so it is resized by hand too.
    func setExpanded(_ expanded: Bool, animated: Bool) {
        guard expanded != isExpanded else { return }
        isExpanded = expanded
        palette.isHidden = !expanded
        if expanded {
            NSLayoutConstraint.deactivate(collapsedConstraints)
            NSLayoutConstraint.activate(expandedConstraints)
        } else {
            NSLayoutConstraint.deactivate(expandedConstraints)
            NSLayoutConstraint.activate(collapsedConstraints)
        }
        let size = systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        let frame = CGRect(origin: frame.origin, size: size)
        if animated {
            UIView.animate(withDuration: 0.22) { self.frame = frame; self.layoutIfNeeded() }
        } else {
            self.frame = frame
        }
    }

    // MARK: - Ball

    private func refreshTint() {
        tintLayer.backgroundColor = UIColor { trait in
            ThemeTokens.Color.gradientStart.withAlphaComponent(trait.userInterfaceStyle == .dark ? 0.42 : 0)
        }.cgColor
    }

    private func configureBall() {
        ball.accessibilityIdentifier = "annotation.ball"
        ball.accessibilityLabel = "工具"
        ball.accessibilityHint = "点一下收起或展开工具，拖动可以移动"
        ball.backgroundColor = .clear
        ball.tintColor = ThemeTokens.Color.textOnColor
        refreshBall()
    }

    /// The ball shows the tool that a tap on the canvas will use.
    private func refreshBall() {
        // Always an original, pre-coloured image: a template on a button that
        // sits over a gradient view rendered blank on device.
        let white = ThemeTokens.Color.textOnColor
        let configuration = UIImage.SymbolConfiguration(pointSize: 21, weight: .bold)
        let glyph: UIImage?
        switch tool {
        case .mosaic:
            glyph = ScreenshotAnnotationGlyphs.mosaicGlyph().withTintColor(white, renderingMode: .alwaysOriginal)
        case .brush:
            glyph = UIImage(lucideId: "pencil")?.withTintColor(white, renderingMode: .alwaysOriginal)
        case .rect:
            // `textformat` is the SF symbol for text, but it localises: in a
            // Chinese UI it draws the words 格式. The text tool is the word
            // 文字 in the row, so the ball carries its first character.
            glyph = UIImage(systemName: "rectangle.dashed", withConfiguration: configuration)?
                .withTintColor(white, renderingMode: .alwaysOriginal)
        case .text:
            glyph = ScreenshotAnnotationGlyphs.characterGlyph("文", color: white)
        }
        if let glyph { ball.setImage(glyph, for: .normal) }
        ball.accessibilityValue = accessibilityName(of: tool)
    }

    private func accessibilityName(of tool: ScreenshotAnnotationCanvasView.Tool) -> String {
        switch tool {
        case .mosaic: return "马赛克"
        case .brush: return "画笔"
        case .rect: return "框选"
        case .text: return "文字"
        }
    }

    // MARK: - Width

    private func configureWidthButton() {
        widthButton.accessibilityIdentifier = "annotation.brushWidth"
        widthButton.accessibilityLabel = "笔触"
        widthButton.tintColor = ThemeTokens.Color.text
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

    // MARK: - Selection

    private func updateSelection() {
        let selected = [rectButton: tool == .rect, brushButton: tool == .brush,
                        mosaicButton: tool == .mosaic, textButton: tool == .text]
        for (button, isSelected) in selected {
            button.backgroundColor = isSelected ? ThemeTokens.Color.primarySoft : .clear
            button.tintColor = isSelected ? ThemeTokens.Color.primary : ThemeTokens.Color.text
            button.setTitleColor(isSelected ? ThemeTokens.Color.primary : ThemeTokens.Color.text, for: .normal)
            button.accessibilityTraits = isSelected ? [.button, .selected] : [.button]
        }
    }

    @objc private func tapBall() { setExpanded(!isExpanded, animated: true) }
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

    /// Moves the unit with the finger, clamped so it never leaves the canvas.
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

private extension ScreenshotAnnotationToolbar {
    /// The brand gradient at full strength in both appearances: the dark
    /// variants of the same tokens are muted and the ball sank into the
    /// surface it was meant to stand out from.
    static var vividGradient: [CGColor] {
        [ThemeTokens.Gradients.brand.start.cgColor, ThemeTokens.Gradients.brand.end.cgColor]
    }

}

private func makeToolButton(_ image: UIImage?, _ label: String, identifier: String) -> UIButton {
    let button = UIButton(type: .system)
    button.setImage(image, for: .normal)
    button.tintColor = ThemeTokens.Color.text
    button.accessibilityLabel = label
    button.accessibilityIdentifier = identifier
    button.accessibilityHint = label
    button.widthAnchor.constraint(equalToConstant: ScreenshotAnnotationToolbar.toolSide).isActive = true
    button.heightAnchor.constraint(equalToConstant: ScreenshotAnnotationToolbar.toolSide).isActive = true
    button.layer.cornerRadius = ScreenshotAnnotationToolbar.toolSide / 2
    button.layer.masksToBounds = true
    return button
}

private func makeToolButton(lucideId: String, _ label: String, identifier: String) -> UIButton {
    makeToolButton(UIImage(lucideId: lucideId)?.withTintColor(ThemeTokens.Color.text, renderingMode: .alwaysOriginal),
                   label, identifier: identifier)
}

private func makeToolButton(symbol: String, _ label: String, identifier: String) -> UIButton {
    let configuration = UIImage.SymbolConfiguration(pointSize: 20, weight: .bold)
    let image = UIImage(systemName: symbol, withConfiguration: configuration)?.withRenderingMode(.alwaysTemplate)
    return makeToolButton(image, label, identifier: identifier)
}

/// The text tool is labelled with the word, not an icon: a glyph for "text"
/// reads as "edit" and sat next to the brush looking like a second brush.
private func makeTextToolButton(identifier: String) -> UIButton {
    let button = UIButton(type: .system)
    button.setTitle("文字", for: .normal)
    button.titleLabel?.font = ThemeTokens.Typography.headline.withSize(14)
    button.setTitleColor(ThemeTokens.Color.text, for: .normal)
    button.accessibilityLabel = "文字"
    button.accessibilityIdentifier = identifier
    button.accessibilityHint = "文字"
    button.widthAnchor.constraint(equalToConstant: ScreenshotAnnotationToolbar.toolSide + 8).isActive = true
    button.heightAnchor.constraint(equalToConstant: ScreenshotAnnotationToolbar.toolSide).isActive = true
    button.layer.cornerRadius = ScreenshotAnnotationToolbar.toolSide / 2
    button.layer.masksToBounds = true
    return button
}
