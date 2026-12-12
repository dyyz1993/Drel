import UIKit
import WebBridgeKit

// MARK: - Hold menus & marker picker

extension ScreenshotAnnotationDock {
    @objc func holdMosaic(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        showMenu(above: mosaicButton, items: MosaicIcon.allCases.map { icon in
            (icon.lucide.templateImage() ?? UIImage(), icon == mosaicIcon, { [weak self] in
                self?.setMosaicIcon(icon)
                self?.onHint?(L10n.tr(icon.hintKey))
            })
        })
    }

    @objc func holdBrush(_ recognizer: UILongPressGestureRecognizer) {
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
    @objc func holdMarker(_ recognizer: UILongPressGestureRecognizer) {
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
    func trackMarker(in recognizer: UILongPressGestureRecognizer) {
        guard let picker = markerPicker, let origin = holdOrigin else { return }
        let here = recognizer.location(in: superview)
        let slid = hypot(here.x - origin.x, here.y - origin.y) > 10
        let under = slid ? picker.index(at: recognizer.location(in: picker), sideways: 12) : nil
        guard under != pickedMarker else { return }
        pickedMarker = under
        picker.highlight(under)
        if under != nil { ScreenshotAnnotationHaptics.slid() }
    }

    func openMarkerPicker() {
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

    func closeMarkerPicker() {
        markerPicker?.removeFromSuperview()
        markerPicker = nil
        pickedMarker = nil
    }

    /// The stroke width drawn as a dot, the way the width control always showed it.
    static func dot(_ width: CGFloat) -> UIImage {
        let side: CGFloat = 46
        let diameter = width * 2.4
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            ThemeTokens.Color.textOnColor.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: (side - diameter) / 2, y: (side - diameter) / 2, width: diameter, height: diameter))
        }
    }

    /// A glass pill of 46 pt buttons right above one of the bar's buttons.
    /// Tapping anywhere else closes it.
    func showMenu(above button: UIView, items: [(UIImage, Bool, () -> Void)]) {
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

    @objc func tapShield() { dismissMenus() }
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
    /// and never closer than the circles' own diameter + gap.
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

    /// One colour-coded number circle, drawn exactly like the markers on the picture.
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
