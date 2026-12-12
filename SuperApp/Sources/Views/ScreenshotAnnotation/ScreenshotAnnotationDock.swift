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
    /// The user held the number button down, slid onto one of the numbers
    /// already on the picture and let go there.
    var onMarkerPick: ((Int) -> Void)?

    private(set) var tool: Tool = .marker
    private(set) var brushWidth: CGFloat = ScreenshotAnnotationCanvasView.brushWidthPresets[1]
    private(set) var placement: Placement = .bottom
    private(set) var isFolded = false
    private(set) var mosaicIcon: MosaicIcon
    /// How much of the container's bottom the keyboard covers while a note
    /// is being typed; the bar rides above it so the tools stay reachable.
    var bottomLift: CGFloat?
    /// The numbers on the picture, lowest first: what holding the number
    /// button down offers.
    var placedMarkers: [Int] = [] {
        didSet {
            if placedMarkers != oldValue { closeMarkerPicker() }
            // VoiceOver has no press-and-slide: there every number is an
            // action on the button instead.
            markerButton.accessibilityCustomActions = placedMarkers.map { index in
                UIAccessibilityCustomAction(name: L10n.tr("annotation.note.badge", index)) { [weak self] _ in
                    guard let self else { return false }
                    self.onMarkerPick?(index)
                    return true
                }
            }
        }
    }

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
    private let sendButton = ScreenshotAnnotationDockToolButton()
    /// Shown above the bar while the user picks a mosaic glyph or a brush width.
    private var menu: ScreenshotAnnotationGlassView?
    private var dismissShield: UIView?
    /// Shown above the number button for as long as it is held down.
    private var markerPicker: ScreenshotAnnotationMarkerPicker?
    /// The row of the picker the finger is on.
    private var pickedMarker: Int?
    /// Where the finger pressed the number button, in the container's
    /// coordinates: sliding has to start from there.
    private var holdOrigin: CGPoint?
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
        closeMarkerPicker()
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
            sendButton.showsLabel = true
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
            sendButton.showsLabel = false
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
        markerButton.accessibilityHint = L10n.tr("annotation.tool.marker.hint")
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
        // picks a stroke width; holding the number button offers the numbers
        // already on the picture. None of them takes a slot on the bar.
        let mosaicHold = UILongPressGestureRecognizer(target: self, action: #selector(holdMosaic(_:)))
        mosaicHold.minimumPressDuration = 0.45
        mosaicButton.addGestureRecognizer(mosaicHold)
        let brushHold = UILongPressGestureRecognizer(target: self, action: #selector(holdBrush(_:)))
        brushHold.minimumPressDuration = 0.45
        brushButton.addGestureRecognizer(brushHold)
        let markerHold = UILongPressGestureRecognizer(target: self, action: #selector(holdMarker(_:)))
        markerHold.minimumPressDuration = 0.45
        markerButton.addGestureRecognizer(markerHold)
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

    /// Holding the number button offers the numbers already on the picture
    /// as a column above it. Sliding up moves the gold ring from one to the
    /// next — a tick per change — and letting go jumps to the one under the
    /// finger.
    @objc private func holdMarker(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            guard !isFolded else { return }
            guard !placedMarkers.isEmpty else {
                onHint?(L10n.tr("annotation.hint.noMarkers"))
                return
            }
            holdOrigin = recognizer.location(in: superview)
            openMarkerPicker()
        case .changed:
            trackMarker(in: recognizer)
        case .ended:
            trackMarker(in: recognizer)
            let picked = pickedMarker
            closeMarkerPicker()
            if let picked {
                ScreenshotAnnotationHaptics.picked()
                onMarkerPick?(picked)
            }
        case .cancelled, .failed:
            closeMarkerPicker()
        default:
            break
        }
    }

    /// The gold ring follows the finger once it has left the spot it pressed,
    /// and comes off when the finger is back on that spot: releasing without
    /// sliding never picks. A column that reaches down to the button — a
    /// small phone with the keyboard up — is harmless that way.
    private func trackMarker(in recognizer: UILongPressGestureRecognizer) {
        guard let picker = markerPicker, let origin = holdOrigin else { return }
        let here = recognizer.location(in: superview)
        let slid = hypot(here.x - origin.x, here.y - origin.y) > 10
        let under = slid ? picker.index(at: recognizer.location(in: picker), sideways: 12) : nil
        guard under != pickedMarker else { return }
        pickedMarker = under
        picker.highlight(under)
        if under != nil { ScreenshotAnnotationHaptics.slid() }
    }

    private func openMarkerPicker() {
        guard let container = superview else { return }
        dismissMenus()
        let ceiling = container.safeAreaInsets.top + 8
        let floor = container.bounds.height - 8
        let buttonTop = markerButton.convert(CGPoint(x: markerButton.bounds.minX, y: markerButton.bounds.minY), to: container).y
        let buttonCentre = markerButton.convert(CGPoint(x: markerButton.bounds.midX, y: markerButton.bounds.midY), to: container)
        let count = placedMarkers.count
        let pitch: CGFloat
        let size: CGSize
        let origin: CGPoint
        if placement == .left {
            // Beside the bar: above the number button there is only the grip.
            pitch = ScreenshotAnnotationMarkerPicker.rowPitch(count: count, room: floor - ceiling)
            size = ScreenshotAnnotationMarkerPicker.size(for: count, rowPitch: pitch)
            origin = CGPoint(x: frame.maxX + 8, y: min(max(buttonTop - size.height, ceiling), floor - size.height))
        } else {
            // Right above the bar. While a note is being typed the bar rides
            // above the keyboard, and the rows pack closer to stay above it.
            pitch = ScreenshotAnnotationMarkerPicker.rowPitch(count: count, room: frame.minY - 10 - ceiling)
            size = ScreenshotAnnotationMarkerPicker.size(for: count, rowPitch: pitch)
            let x = min(max(buttonCentre.x - size.width / 2, 10), container.bounds.width - size.width - 10)
            origin = CGPoint(x: x, y: max(frame.minY - 10 - size.height, ceiling))
        }
        let picker = ScreenshotAnnotationMarkerPicker(indices: placedMarkers, rowPitch: pitch)
        picker.frame = CGRect(origin: origin, size: size)
        container.addSubview(picker)
        // The rows must have their frames before the finger moves onto them.
        picker.layoutIfNeeded()
        markerPicker = picker
        pickedMarker = nil
        ScreenshotAnnotationHaptics.opened()
    }

    private func closeMarkerPicker() {
        markerPicker?.removeFromSuperview()
        markerPicker = nil
        pickedMarker = nil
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
        // The glass dock stays dark in both appearances, so resolve the green
        // token for light paper (`#16A34A`) to keep white-on-green legible in
        // dark mode as well.
        let light = UITraitCollection(userInterfaceStyle: .light)
        sendButton.fillColor = ThemeTokens.Color.success.resolvedColor(with: light)
        sendButton.configure(icon: LucideIcon.check.templateImage(),
                             text: L10n.tr("annotation.send"),
                             identifier: "annotation.send")
        sendButton.addTarget(self, action: #selector(tapSend), for: .touchUpInside)
    }

    @objc private func tapSend() {
        dismissMenus()
        onSend?()
    }
}

/// The numbers already on the picture, in a glass column above the number
/// button: 1 nearest the button, the highest at the top. It lives only while
/// the button is held down — the dock moves the gold ring to whichever row is
/// under the finger — and it takes no touches itself.
final class ScreenshotAnnotationMarkerPicker: UIView {
    private enum Metrics {
        static let rowSide: CGFloat = 40
        static let gap: CGFloat = 4
        static let inset: CGFloat = 6
    }

    private let glass = ScreenshotAnnotationGlassView(cornerRadius: 18)
    private let rows: [Row]
    /// From one row's top edge to the next's.
    private let pitch: CGFloat

    /// `indices` lowest first; the column is read from the bottom up.
    init(indices: [Int], rowPitch pitch: CGFloat) {
        rows = indices.reversed().map { Row(index: $0) }
        self.pitch = pitch
        super.init(frame: .zero)
        accessibilityIdentifier = "annotation.markerPicker"
        isAccessibilityElement = false
        isUserInteractionEnabled = false
        addSubview(glass)
        rows.forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// How far apart the rows sit so `count` numbers fit in `room` points:
    /// the usual 44 pt, packed closer only when there is not that much room,
    /// and never closer than the circles' own 30 pt.
    static func rowPitch(count: Int, room: CGFloat) -> CGFloat {
        let usual = Metrics.rowSide + Metrics.gap
        guard count > 0 else { return usual }
        let tightest = ScreenshotAnnotation.markerDiameter + Metrics.gap
        let fitted = (room - Metrics.inset * 2 + Metrics.gap) / CGFloat(count)
        return min(usual, max(tightest, fitted))
    }

    static func size(for count: Int, rowPitch pitch: CGFloat) -> CGSize {
        CGSize(width: Metrics.rowSide + Metrics.inset * 2,
               height: CGFloat(count) * pitch - Metrics.gap + Metrics.inset * 2)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds
        for (offset, row) in rows.enumerated() {
            row.frame = CGRect(x: Metrics.inset, y: Metrics.inset + CGFloat(offset) * pitch,
                               width: Metrics.rowSide, height: pitch - Metrics.gap)
        }
    }

    /// The number under a point, in the picker's coordinates. Half the gap
    /// above and below a row counts as part of it, so sliding never falls
    /// between two; sideways the finger may stray by `slack`.
    func index(at point: CGPoint, sideways slack: CGFloat) -> Int? {
        guard point.x >= -slack, point.x <= bounds.width + slack else { return nil }
        return rows.first {
            point.y >= $0.frame.minY - Metrics.gap / 2 && point.y < $0.frame.maxY + Metrics.gap / 2
        }?.index
    }

    /// The gold ring follows the finger; nil takes it off every row.
    func highlight(_ index: Int?) {
        for row in rows {
            row.isEmphasised = row.index == index
            // Packed tight, a circle spills over its row: the ringed one is
            // drawn over its neighbours, not under them.
            if row.isEmphasised { bringSubviewToFront(row) }
        }
    }

    /// One red number circle, drawn exactly like the markers on the picture.
    private final class Row: UIView {
        let index: Int
        var isEmphasised = false {
            didSet { if isEmphasised != oldValue { setNeedsDisplay() } }
        }

        init(index: Int) {
            self.index = index
            super.init(frame: .zero)
            backgroundColor = .clear
            isOpaque = false
            accessibilityIdentifier = "annotation.markerPick.\(index)"
            isAccessibilityElement = true
            accessibilityTraits = [.staticText]
            accessibilityLabel = L10n.tr("annotation.note.badge", index)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func draw(_ rect: CGRect) {
            guard let context = UIGraphicsGetCurrentContext() else { return }
            ScreenshotAnnotationMarkers.draw(index, at: CGPoint(x: bounds.midX, y: bounds.midY),
                                             diameter: ScreenshotAnnotation.markerDiameter,
                                             selected: isEmphasised, in: context)
        }
    }
}

/// The editor's haptics. They need a device: the simulator has no Taptic
/// Engine, so there the calls do nothing.
@MainActor
enum ScreenshotAnnotationHaptics {
    private static let selection = UISelectionFeedbackGenerator()
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)

    /// The column of numbers opened under the finger.
    static func opened() { light.impactOccurred(intensity: 0.7) }

    /// The finger slid onto another number.
    static func slid() { selection.selectionChanged() }

    /// A number was picked.
    static func picked() { medium.impactOccurred() }
}
