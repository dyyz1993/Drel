import UIKit
import WebBridgeKit

/// The editor's tool bar, a glass capsule: `[grip] [number] [brush] [frame]
/// [mosaic] [text] [send]`. The grip drags it — let go near the left edge and
/// it parks there as a vertical, icons-only column; let go anywhere else and
/// it returns to the bottom. A tap on the grip folds it to a round handle
/// and back.
///
/// Every size here is the approved prototype's CSS (`#dock`, `.tool`,
/// `#grip`, `.send`, `#dock.left`, `#dock.folded`).
final class ScreenshotAnnotationDock: UIView {
    typealias Tool = ScreenshotAnnotationCanvasView.Tool

    /// The glyph the mosaic button wears; the user picks it by holding the
    /// button down, and the choice is kept.
    enum MosaicIcon: String, CaseIterable {
        case eraser, brush, sprayCan

        var lucide: LucideIcon {
            switch self {
            case .eraser: return .eraser
            case .brush: return .brush
            case .sprayCan: return .sprayCan
            }
        }

        var hintKey: String { "annotation.hint.mosaicIcon.\(rawValue)" }
    }

    enum Placement { case bottom, left }

    var onToolChange: ((Tool) -> Void)?
    var onBrushWidthChange: ((CGFloat) -> Void)?
    var onSend: (() -> Void)?
    /// One line to show as a toast (a hint for the tool just picked).
    var onHint: ((String) -> Void)?

    private(set) var tool: Tool = .marker
    private(set) var brushWidth: CGFloat = ScreenshotAnnotationCanvasView.brushWidthPresets[1]
    private(set) var placement: Placement = .bottom
    private(set) var isFolded = false
    private(set) var mosaicIcon: MosaicIcon
    /// How much of the container's bottom the keyboard covers while a note
    /// is being typed; the bar rides above it so the tools stay reachable.
    var bottomLift: CGFloat?

    static let mosaicIconDefaultsKey = "drel.annotation.mosaicIcon"
    static let brushWidthDefaultsKey = "drel.annotation.brushWidth"

    private enum Metrics {
        static let sideInset: CGFloat = 14
        static let leftInset: CGFloat = 10
        static let bottomGap: CGFloat = 22
        static let height: CGFloat = 66
        static let toolWidth: CGFloat = 52
        static let toolHeight: CGFloat = 54
        static let gripWidth: CGFloat = 30
        static let sendSide: CGFloat = 54
        static let leftWidth: CGFloat = 62
        static let leftToolWidth: CGFloat = 50
        static let leftToolHeight: CGFloat = 46
        static let leftGripHeight: CGFloat = 28
        static let leftHeight: CGFloat = 328
        static let foldedSide: CGFloat = 54
        static let foldedGripSide: CGFloat = 44
        static let radius: CGFloat = 22
        static let snapLeftX: CGFloat = 120
        static let menuButtonSide: CGFloat = 46
    }

    private let glass = ScreenshotAnnotationGlassView(cornerRadius: Metrics.radius)
    private let gripButton = UIButton(type: .custom)
    private let markerButton = ScreenshotAnnotationDockToolButton()
    private let brushButton = ScreenshotAnnotationDockToolButton()
    private let rectButton = ScreenshotAnnotationDockToolButton()
    private let mosaicButton = ScreenshotAnnotationDockToolButton()
    private let textButton = ScreenshotAnnotationDockToolButton()
    private let sendButton = UIButton(type: .custom)
    /// Shown above the bar while the user picks a mosaic glyph or a brush width.
    private var menu: ScreenshotAnnotationGlassView?
    private var dismissShield: UIView?
    /// Where the finger holds the grip, in the container's coordinates.
    private var grabOffset: CGPoint = .zero
    private var hasDragged = false

    override init(frame: CGRect) {
        mosaicIcon = MosaicIcon(rawValue: UserDefaults.standard.string(forKey: Self.mosaicIconDefaultsKey) ?? "")
            ?? .eraser
        if let saved = UserDefaults.standard.object(forKey: Self.brushWidthDefaultsKey) as? NSNumber,
           let width = ScreenshotAnnotationCanvasView.brushWidthPresets
               .first(where: { abs($0 - CGFloat(saved.doubleValue)) < 0.001 }) {
            brushWidth = width
        }
        super.init(frame: frame)
        backgroundColor = .clear
        isAccessibilityElement = false
        addSubview(glass)
        configureGrip()
        configureTools()
        configureSend()
        addSubview(gripButton)
        [markerButton, brushButton, rectButton, mosaicButton, textButton, sendButton].forEach(addSubview)
        let drag = UIPanGestureRecognizer(target: self, action: #selector(dragGrip(_:)))
        drag.maximumNumberOfTouches = 1
        gripButton.addGestureRecognizer(drag)
        select(tool: .marker)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    // MARK: - State

    func select(tool: Tool) {
        self.tool = tool
        markerButton.isSelected = tool == .marker
        brushButton.isSelected = tool == .brush
        rectButton.isSelected = tool == .rect
        mosaicButton.isSelected = tool == .mosaic
        textButton.isSelected = tool == .text
    }

    /// The number the next tap on the picture places, shown on the number
    /// button; "·" once all ten are used.
    func setNextMarkerIndex(_ next: Int) {
        markerButton.badge = next <= ScreenshotAnnotationDocument.maximumMarkers ? String(next) : "·"
        markerButton.accessibilityValue = markerButton.badge
    }

    func setBrushWidth(_ width: CGFloat) {
        brushWidth = width
        UserDefaults.standard.set(width, forKey: Self.brushWidthDefaultsKey)
    }

    func setMosaicIcon(_ icon: MosaicIcon) {
        mosaicIcon = icon
        UserDefaults.standard.set(icon.rawValue, forKey: Self.mosaicIconDefaultsKey)
        mosaicButton.icon = icon.lucide.templateImage()
        mosaicButton.accessibilityValue = L10n.tr(icon.hintKey)
    }

    func dismissMenus() {
        menu?.removeFromSuperview()
        menu = nil
        dismissShield?.removeFromSuperview()
        dismissShield = nil
    }

    /// Folds the bar to a round handle, or unfolds it to where it was parked.
    func setFolded(_ folded: Bool, animated: Bool) {
        guard folded != isFolded else { return }
        isFolded = folded
        dismissMenus()
        setNeedsLayout()
        layoutInContainer(animated: animated)
    }

    // MARK: - Placement

    /// Puts the bar where its state says it belongs: bottom, parked left, or
    /// folded. Call after the container's layout and after any state change.
    func layoutInContainer(animated: Bool) {
        guard let container = superview, container.bounds.width > 0 else { return }
        let target = targetFrame(in: container)
        let changes = { self.frame = target; self.layoutIfNeeded() }
        if animated {
            UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseOut, .beginFromCurrentState], animations: changes)
        } else {
            changes()
        }
    }

    private func targetFrame(in container: UIView) -> CGRect {
        let bounds = container.bounds
        let bottom = bottomLift.map { $0 + 8 } ?? max(Metrics.bottomGap, container.safeAreaInsets.bottom + 8)
        if isFolded {
            return CGRect(x: Metrics.sideInset, y: bounds.height - bottom - Metrics.foldedSide,
                          width: Metrics.foldedSide, height: Metrics.foldedSide)
        }
        switch placement {
        case .bottom:
            return CGRect(x: Metrics.sideInset, y: bounds.height - bottom - Metrics.height,
                          width: bounds.width - Metrics.sideInset * 2, height: Metrics.height)
        case .left:
            return CGRect(x: Metrics.leftInset, y: ((bounds.height - Metrics.leftHeight) / 2).rounded(),
                          width: Metrics.leftWidth, height: Metrics.leftHeight)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds
        glass.isParked = placement == .left && !isFolded
        // Folded, the bar is a round handle; parked or at the bottom, a capsule.
        glass.cornerRadius = isFolded ? Metrics.foldedSide / 2 : Metrics.radius
        let tools: [ScreenshotAnnotationDockToolButton] = [markerButton, brushButton, rectButton, mosaicButton, textButton]
        let expanded = !isFolded
        tools.forEach { $0.isHidden = !expanded }
        sendButton.isHidden = !expanded
        if isFolded {
            let side = Metrics.foldedGripSide
            gripButton.frame = CGRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
            gripButton.imageView?.transform = .identity
            return
        }
        switch placement {
        case .bottom:
            let y: CGFloat = 6
            gripButton.frame = CGRect(x: 4, y: y, width: Metrics.gripWidth, height: Metrics.toolHeight)
            gripButton.imageView?.transform = .identity
            let areaX = 4 + Metrics.gripWidth + 2
            let areaWidth = bounds.width - areaX - 2 - Metrics.sendSide - 6
            let free = max(0, areaWidth - CGFloat(tools.count) * Metrics.toolWidth)
            let gap = free / CGFloat(tools.count)
            let step = Metrics.toolWidth + gap
            for (offset, button) in tools.enumerated() {
                let x = areaX + gap / 2 + CGFloat(offset) * step
                button.showsLabel = true
                button.frame = CGRect(x: x, y: y, width: Metrics.toolWidth, height: Metrics.toolHeight)
            }
            sendButton.frame = CGRect(x: bounds.width - 6 - Metrics.sendSide, y: y, width: Metrics.sendSide, height: Metrics.sendSide)
        case .left:
            var y: CGFloat = 6
            gripButton.frame = CGRect(x: 6, y: y, width: Metrics.leftToolWidth, height: Metrics.leftGripHeight)
            gripButton.imageView?.transform = CGAffineTransform(rotationAngle: .pi / 2)
            y += Metrics.leftGripHeight + 2
            for button in tools {
                button.showsLabel = false
                button.frame = CGRect(x: 6, y: y, width: Metrics.leftToolWidth, height: Metrics.leftToolHeight)
                y += Metrics.leftToolHeight + 2
            }
            y += 2
            sendButton.frame = CGRect(x: 6, y: y, width: Metrics.leftToolWidth, height: Metrics.leftToolHeight)
        }
    }

    // MARK: - Grip

    private func configureGrip() {
        gripButton.accessibilityIdentifier = "annotation.grip"
        gripButton.accessibilityLabel = L10n.tr("annotation.grip")
        gripButton.accessibilityHint = L10n.tr("annotation.grip.hint")
        gripButton.setImage(LucideIcon.gripVertical.templateImage(), for: .normal)
        gripButton.tintColor = UIColor.white.withAlphaComponent(0.72)
        gripButton.adjustsImageWhenHighlighted = false
        gripButton.addTarget(self, action: #selector(tapGrip), for: .touchUpInside)
    }

    @objc private func tapGrip() {
        dismissMenus()
        setFolded(!isFolded, animated: true)
        onHint?(L10n.tr(isFolded ? "annotation.hint.dockFolded" : "annotation.hint.dockExpanded"))
    }

    /// The grip follows the finger; on release the bar snaps to the left
    /// edge when the finger is within 120 pt of it, and to the bottom
    /// otherwise. A touch that never moved is a tap, which folds the bar.
    @objc private func dragGrip(_ recognizer: UIPanGestureRecognizer) {
        guard let container = superview else { return }
        switch recognizer.state {
        case .began:
            dismissMenus()
            grabOffset = CGPoint(x: recognizer.location(in: container).x - frame.minX,
                                 y: recognizer.location(in: container).y - frame.minY)
            hasDragged = false
            container.bringSubviewToFront(self)
        case .changed:
            let translation = recognizer.translation(in: container)
            if !hasDragged {
                guard hypot(translation.x, translation.y) > 8 else { return }
                hasDragged = true
                if isFolded { isFolded = false; setNeedsLayout(); layoutIfNeeded() }
            }
            let location = recognizer.location(in: container)
            frame.origin = CGPoint(
                x: min(max(location.x - grabOffset.x, 8), container.bounds.width - bounds.width - 8),
                y: min(max(location.y - grabOffset.y, container.safeAreaInsets.top + 8),
                       container.bounds.height - bounds.height - 8)
            )
        case .ended, .cancelled:
            guard hasDragged else { return }
            let location = recognizer.location(in: container)
            let goesLeft = location.x < Metrics.snapLeftX
            if goesLeft != (placement == .left) {
                placement = goesLeft ? .left : .bottom
                if goesLeft { onHint?(L10n.tr("annotation.hint.dockLeft")) }
            }
            layoutInContainer(animated: true)
        default:
            break
        }
    }

    // MARK: - Tools

    private func configureTools() {
        markerButton.identifier = "annotation.tool.marker"
        markerButton.labelText = L10n.tr("annotation.tool.marker")
        markerButton.badge = "1"
        markerButton.addTarget(self, action: #selector(tapMarker), for: .touchUpInside)
        brushButton.configure(icon: LucideIcon.edit.templateImage(), text: L10n.tr("annotation.tool.brush"),
                              identifier: "annotation.tool.brush")
        brushButton.addTarget(self, action: #selector(tapBrush), for: .touchUpInside)
        rectButton.configure(icon: LucideIcon.boxSelect.templateImage(), text: L10n.tr("annotation.tool.rect"),
                             identifier: "annotation.tool.rect")
        rectButton.addTarget(self, action: #selector(tapRect), for: .touchUpInside)
        mosaicButton.configure(icon: nil, text: L10n.tr("annotation.tool.mosaic"), identifier: "annotation.tool.mosaic")
        mosaicButton.addTarget(self, action: #selector(tapMosaic), for: .touchUpInside)
        textButton.configure(icon: LucideIcon.type.templateImage(), text: L10n.tr("annotation.tool.text"),
                             identifier: "annotation.tool.text")
        textButton.addTarget(self, action: #selector(tapText), for: .touchUpInside)
        setMosaicIcon(mosaicIcon)
        // Holding the mosaic button swaps its glyph; holding the brush button
        // picks a stroke width. Neither takes a slot on the bar.
        let mosaicHold = UILongPressGestureRecognizer(target: self, action: #selector(holdMosaic(_:)))
        mosaicHold.minimumPressDuration = 0.45
        mosaicButton.addGestureRecognizer(mosaicHold)
        let brushHold = UILongPressGestureRecognizer(target: self, action: #selector(holdBrush(_:)))
        brushHold.minimumPressDuration = 0.45
        brushButton.addGestureRecognizer(brushHold)
    }

    private func pick(_ tool: Tool, hint key: String) {
        dismissMenus()
        select(tool: tool)
        onToolChange?(tool)
        onHint?(L10n.tr(key))
    }

    @objc private func tapMarker() { pick(.marker, hint: "annotation.hint.marker") }
    @objc private func tapBrush() { pick(.brush, hint: "annotation.hint.brush") }
    @objc private func tapRect() { pick(.rect, hint: "annotation.hint.frame") }
    @objc private func tapMosaic() { pick(.mosaic, hint: "annotation.hint.mosaic") }
    @objc private func tapText() { pick(.text, hint: "annotation.hint.text") }

    @objc private func holdMosaic(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        showMenu(above: mosaicButton, items: MosaicIcon.allCases.map { icon in
            (icon.lucide.templateImage() ?? UIImage(), icon == mosaicIcon, { [weak self] in
                self?.setMosaicIcon(icon)
                self?.onHint?(L10n.tr(icon.hintKey))
            })
        })
    }

    @objc private func holdBrush(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        showMenu(above: brushButton, items: ScreenshotAnnotationCanvasView.brushWidthPresets.map { width in
            (Self.dot(width), abs(width - brushWidth) < 0.001, { [weak self] in
                self?.setBrushWidth(width)
                self?.onBrushWidthChange?(width)
            })
        })
    }

    /// The stroke width drawn as a dot, the way the width control always showed it.
    private static func dot(_ width: CGFloat) -> UIImage {
        let side: CGFloat = 46
        let diameter = width * 2.4
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            ThemeTokens.Color.textOnColor.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: (side - diameter) / 2, y: (side - diameter) / 2, width: diameter, height: diameter))
        }
    }

    /// A glass pill of 46 pt buttons right above one of the bar's buttons.
    /// Tapping anywhere else closes it.
    private func showMenu(above button: UIView, items: [(UIImage, Bool, () -> Void)]) {
        guard let container = superview else { return }
        dismissMenus()
        let shield = UIView(frame: container.bounds)
        shield.backgroundColor = .clear
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapShield))
        shield.addGestureRecognizer(tap)
        container.insertSubview(shield, belowSubview: self)
        dismissShield = shield

        let menu = ScreenshotAnnotationGlassView(cornerRadius: Metrics.radius)
        menu.accessibilityIdentifier = "annotation.dockMenu"
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 6
        let side = Metrics.menuButtonSide
        for (image, isSelected, action) in items {
            let item = UIButton(type: .custom)
            item.setImage(image, for: .normal)
            item.tintColor = ThemeTokens.Color.textOnColor
            item.layer.cornerRadius = 13
            item.layer.masksToBounds = true
            item.backgroundColor = isSelected ? ThemeTokens.Color.annotationAccent.withAlphaComponent(0.92)
                                               : UIColor.white.withAlphaComponent(0.1)
            item.accessibilityTraits = isSelected ? [.button, .selected] : [.button]
            item.addAction(UIAction { [weak self] _ in action(); self?.dismissMenus() }, for: .touchUpInside)
            item.widthAnchor.constraint(equalToConstant: side).isActive = true
            item.heightAnchor.constraint(equalToConstant: side).isActive = true
            stack.addArrangedSubview(item)
        }
        menu.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: menu.topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: menu.bottomAnchor, constant: -6),
            stack.leadingAnchor.constraint(equalTo: menu.leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: menu.trailingAnchor, constant: -6)
        ])
        let width = CGFloat(items.count) * side + CGFloat(items.count - 1) * 6 + 12
        let height: CGFloat = 58
        let origin: CGPoint
        if placement == .left {
            // Beside the column, level with the button it belongs to.
            let buttonCentre = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: container)
            origin = CGPoint(x: frame.maxX + 8, y: min(max(buttonCentre.y - height / 2, container.safeAreaInsets.top + 8),
                                                       container.bounds.height - height - 8))
        } else {
            let buttonCentre = button.convert(CGPoint(x: button.bounds.midX, y: 0), to: container)
            let x = min(max(buttonCentre.x - width / 2, 10), container.bounds.width - width - 10)
            origin = CGPoint(x: x, y: frame.minY - height - 10)
        }
        menu.frame = CGRect(origin: origin, size: CGSize(width: width, height: height))
        container.addSubview(menu)
        self.menu = menu
    }

    @objc private func tapShield() { dismissMenus() }

    // MARK: - Send

    private func configureSend() {
        sendButton.accessibilityIdentifier = "annotation.send"
        sendButton.accessibilityLabel = L10n.tr("annotation.send")
        sendButton.setImage(LucideIcon.send.templateImage(), for: .normal)
        sendButton.tintColor = ThemeTokens.Color.textOnColor
        sendButton.backgroundColor = UIColor.white.withAlphaComponent(0.14)
        sendButton.layer.cornerRadius = 16
        sendButton.layer.masksToBounds = true
        sendButton.addTarget(self, action: #selector(tapSend), for: .touchUpInside)
    }

    @objc private func tapSend() {
        dismissMenus()
        onSend?()
    }
}
