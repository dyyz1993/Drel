import SwiftUI
import WebBridgeKit

/// The SDK lab entrance under the user's apps: a brand-gradient card with a
/// flask badge, so it reads as an entrance rather than as one more app tile.
struct PWAHomeSDKLabCard: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: ThemeTokens.Spacing.md) {
                Group {
                    if let flask = UIImage(lucideId: "flask-conical") {
                        Image(uiImage: flask)
                            .resizable()
                            .scaledToFit()
                    } else {
                        Image(uiImage: LucideIcon.terminal.templateImage(pointSize: ThemeTokens.Icons.Sizes.md) ?? UIImage())
                    }
                }
                    .renderingMode(.template)
                    .foregroundColor(.white)
                    .frame(width: ThemeTokens.Icons.Sizes.lg, height: ThemeTokens.Icons.Sizes.lg)
                    .frame(width: 44, height: 44)
                    .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: ThemeTokens.CornerRadius.md))
                VStack(alignment: .leading, spacing: ThemeTokens.Spacing.xs) {
                    Text("SDK 体验室")
                        .font(Font.app(ThemeTokens.Typography.rowTitle))
                        .foregroundColor(.white)
                    Text("查接口与版本，直接试设备能力")
                        .font(Font.app(ThemeTokens.Typography.metadata))
                        .foregroundColor(.white.opacity(0.82))
                }
                Spacer(minLength: ThemeTokens.Spacing.sm)
                Image(uiImage: LucideIcon.chevronRight.templateImage(pointSize: ThemeTokens.Icons.Sizes.chevron) ?? UIImage())
                    .renderingMode(.template)
                    .foregroundColor(.white.opacity(0.9))
            }
            .padding(ThemeTokens.Spacing.md)
            .background(
                LinearGradient(
                    colors: [Color.appPrimary, Color(ThemeTokens.Color.accent)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: ThemeTokens.CornerRadius.card)
            )
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityIdentifier("pwaHome.sdkLab")
    }
}
