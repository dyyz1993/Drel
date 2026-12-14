import UIKit
import WebBridgeKit

/// One glass surface of the annotation editor: the top bar's pills, the note
/// field, the dock and its menus, the toasts.
///
/// iOS 26 gets the system's own glass (`UIGlassEffect`, interactive so a
/// control lights up under the finger); earlier systems get a thin material.
/// Either way the dark tint of the approved prototype goes on top: the
/// system glass alone came out near-white on a light screenshot and the
/// white labels sank into it. The tint is a little lighter over the system
/// glass, which already darkens the backdrop some.
///
/// This is a plain `UIView` that *contains* the effect view: a
/// `UIVisualEffectView` only takes content in its `contentView`, and the
/// controls have to go on top of the glass.
final class ScreenshotAnnotationGlassView: UIView {
    /// The left-parked dock is more opaque than the chrome over the picture
    /// (prototype `#dock.left`: `rgba(28,31,40,.72)` against `.42`).
    var isParked = false {
        didSet { refreshTint() }
    }

    var cornerRadius: CGFloat {
        didSet {
            guard cornerRadius != oldValue else { return }
            layer.cornerRadius = cornerRadius
            effectView.layer.cornerRadius = cornerRadius
            sheenLayer.cornerRadius = cornerRadius
            setNeedsLayout()
        }
    }
    private let effectView = UIVisualEffectView()
    private let tintLayer = CALayer()
    private let sheenLayer = CAGradientLayer()

    init(cornerRadius: CGFloat) {
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        backgroundColor = .clear
        layer.cornerRadius = cornerRadius
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        layer.borderColor = UIColor.white.withAlphaComponent(0.14).cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.42
        layer.shadowRadius = 15
        layer.shadowOffset = CGSize(width: 0, height: 10)

        effectView.layer.cornerRadius = cornerRadius
        effectView.layer.cornerCurve = .continuous
        effectView.layer.masksToBounds = true
        if #available(iOS 26.0, *) {
            let glass = UIGlassEffect(style: .regular)
            glass.isInteractive = true
            effectView.effect = glass
        } else {
            effectView.effect = UIBlurEffect(style: .systemUltraThinMaterial)
        }
        addSubview(effectView)
        refreshTint()

        sheenLayer.startPoint = CGPoint(x: 0.1, y: 0)
        sheenLayer.endPoint = CGPoint(x: 0.9, y: 1)
        sheenLayer.colors = [UIColor.white.withAlphaComponent(0.16).cgColor,
                             UIColor.white.withAlphaComponent(0.03).cgColor,
                             UIColor.white.withAlphaComponent(0).cgColor,
                             UIColor.white.withAlphaComponent(0.07).cgColor]
        sheenLayer.locations = [0, 0.38, 0.62, 1]
        sheenLayer.cornerRadius = cornerRadius
        sheenLayer.cornerCurve = .continuous
        layer.addSublayer(sheenLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        effectView.frame = bounds
        tintLayer.frame = bounds
        sheenLayer.frame = bounds
        // The blur has no contents for the shadow to be computed from.
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: cornerRadius).cgPath
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        refreshTint()
    }

    private func refreshTint() {
        let alpha: CGFloat
        if #available(iOS 26.0, *) {
            alpha = isParked ? 0.65 : 0.30
        } else {
            alpha = isParked ? 0.72 : 0.42
        }
        tintLayer.backgroundColor = ThemeTokens.Color.annotationGlass.withAlphaComponent(alpha).cgColor
        if tintLayer.superlayer == nil { effectView.contentView.layer.addSublayer(tintLayer) }
    }
}
