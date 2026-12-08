import UIKit
import WebBridgeKit

/// Where the user writes the note for a numbered marker: a glass capsule
/// right under the top bar — `[①] [input] [✓]` — that appears when a marker
/// is placed or picked and takes the keyboard at once.
///
/// It sits at the top on purpose: the keyboard rises from the bottom and
/// never pushes it (or the picture) around. Every character is handed to the
/// owner as it is typed; the check mark and Enter only put the keyboard
/// away. An empty note is fine — the number stays on the picture.
final class ScreenshotAnnotationNoteField: UIView, UITextFieldDelegate {
    var onTextChange: ((Int, String) -> Void)?
    var onDone: (() -> Void)?

    private(set) var index: Int?
    var isEditing: Bool { index != nil }

    static let height: CGFloat = 52
    static let topGap: CGFloat = 4
    static let sideInset: CGFloat = 12

    private let glass = ScreenshotAnnotationGlassView(cornerRadius: 22)
    private let badge = ScreenshotAnnotationMarkerBadgeView()
    private let field = UITextField()
    private let doneButton = UIButton(type: .custom)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isAccessibilityElement = false
        addSubview(glass)

        field.font = UIFont.systemFont(ofSize: 15)
        field.textColor = ThemeTokens.Color.textOnColor
        field.tintColor = ThemeTokens.Color.annotationAccent
        field.backgroundColor = .clear
        field.borderStyle = .none
        field.placeholder = L10n.tr("annotation.note.placeholder")
        field.attributedPlaceholder = placeholder
        field.returnKeyType = .done
        field.enablesReturnKeyAutomatically = false
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.clearButtonMode = .never
        field.accessibilityIdentifier = "annotation.note.field"
        field.accessibilityLabel = L10n.tr("annotation.note.placeholder")
        field.delegate = self
        field.addTarget(self, action: #selector(textChanged), for: .editingChanged)

        doneButton.accessibilityIdentifier = "annotation.note.done"
        doneButton.accessibilityLabel = L10n.tr("annotation.note.done")
        doneButton.setImage(LucideIcon.check.templateImage(), for: .normal)
        doneButton.tintColor = ThemeTokens.Color.textOnColor
        doneButton.backgroundColor = ThemeTokens.Color.annotationAccent
        doneButton.layer.cornerRadius = 13
        doneButton.layer.cornerCurve = .continuous
        doneButton.layer.masksToBounds = true
        doneButton.addTarget(self, action: #selector(tapDone), for: .touchUpInside)

        [badge, field, doneButton].forEach(addSubview)
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds
        badge.frame = CGRect(x: 10, y: (bounds.height - 30) / 2, width: 30, height: 30)
        doneButton.frame = CGRect(x: bounds.width - 6 - 40, y: 6, width: 40, height: 40)
        field.frame = CGRect(x: badge.frame.maxX + 4, y: 6, width: doneButton.frame.minX - 8 - badge.frame.maxX - 4, height: 40)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        field.attributedPlaceholder = placeholder
    }

    /// White at 60 % over the glass reads as the prototype's muted grey.
    private var placeholder: NSAttributedString {
        NSAttributedString(string: L10n.tr("annotation.note.placeholder"), attributes: [
            .foregroundColor: ThemeTokens.Color.textOnColor.withAlphaComponent(0.6)
        ])
    }

    /// Shows the field for a marker with what was typed before, and focuses it.
    func show(index: Int, text: String) {
        self.index = index
        badge.index = index
        field.text = text
        isHidden = false
        field.becomeFirstResponder()
    }

    /// Switches to another marker without dropping the keyboard.
    func switchTo(index: Int, text: String) {
        guard !isHidden else { return show(index: index, text: text) }
        self.index = index
        badge.index = index
        field.text = text
    }

    /// Puts the keyboard away and hides the field.
    func hide() {
        field.resignFirstResponder()
        index = nil
        isHidden = true
    }

    @objc private func textChanged() {
        guard let index else { return }
        onTextChange?(index, field.text ?? "")
    }

    @objc private func tapDone() { onDone?() }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        onDone?()
        return false
    }
}
