import SwiftUI
import WebBridgeKit

/// Hides the status bar for a lab page that asked the host for fullscreen.
struct SDKLabStatusBarHidden: ViewModifier {
    let hidden: Bool

    func body(content: Content) -> some View {
        if #available(iOS 16.0, *) {
            content.statusBarHidden(hidden)
        } else {
            content.statusBar(hidden: hidden)
        }
    }
}

/// The one way out of a fullscreen lab page: its own navigation bar, with
/// the back button on it, is hidden while the page is fullscreen.
struct SDKLabFullscreenExitButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: ThemeTokens.Spacing.xs) {
                Image(uiImage: LucideIcon.xmark.templateImage() ?? UIImage())
                Text("退出全屏")
            }
        }
        .buttonStyle(.borderedProminent)
        .accessibilityLabel("退出全屏")
        .accessibilityHint("恢复体验室的导航栏和状态栏")
        .accessibilityIdentifier("sdkLab.fullscreen.exit")
    }
}
