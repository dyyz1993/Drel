import SwiftUI
import WebBridgeKit

/// 「使用前须知」: the yellow notice above the device card that says what has
/// to be true before the interface can be tried.
///
/// VoiceOver reads the heading first and then one row per precondition, in
/// table order; the icons are decoration and stay silent.
struct SDKLabPreconditionCallout: View {
    let preconditions: [SDKLabPrecondition]

    /// Light mode keeps the text in the `text` token because `warning` on
    /// `warningSoft` is only 2.9:1 there — fine for the decorative accent
    /// bar, too low for words or for the icon that marks them; dark mode has
    /// 8:1 and uses the bright yellow the token already is.
    static let textUIColor = UIColor { traits in
        traits.userInterfaceStyle == .dark ? ThemeTokens.Color.warning : ThemeTokens.Color.text
    }
    static let textColor = Color(textUIColor)
    /// The bar down the left edge: decoration, so the warning hue is fine.
    private static let accent = Color(ThemeTokens.Color.warning)

    var body: some View {
        VStack(alignment: .leading, spacing: ThemeTokens.Spacing.sm) {
            HStack(spacing: ThemeTokens.Spacing.xs) {
                icon(side: ThemeTokens.Icons.Sizes.sm)
                Text("使用前须知")
                    .font(Font.app(ThemeTokens.Typography.rowTitle))
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(preconditions, id: \.self) { precondition in
                HStack(alignment: .top, spacing: ThemeTokens.Spacing.xs) {
                    icon(side: ThemeTokens.Icons.Sizes.xs)
                        .padding(.top, 2)
                    // The font goes on each half before they are joined, so
                    // the title keeps its weight.
                    let font = Font.app(ThemeTokens.Typography.metadata)
                    (Text(precondition.title).font(font).fontWeight(.semibold)
                        + Text(" \(precondition.detail)").font(font))
                        .fixedSize(horizontal: false, vertical: true)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .foregroundColor(Self.textColor)
        .padding(ThemeTokens.Spacing.md)
        .padding(.leading, ThemeTokens.Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(ThemeTokens.Color.warningSoft), in: RoundedRectangle(cornerRadius: ThemeTokens.CornerRadius.card))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: ThemeTokens.CornerRadius.card)
                .fill(Self.accent)
                .frame(width: 3)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sdkLab.preconditions")
    }

    private func icon(side: CGFloat) -> some View {
        Image(uiImage: UIImage(lucideId: "triangle-alert") ?? UIImage())
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .foregroundColor(Self.textColor)
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}
