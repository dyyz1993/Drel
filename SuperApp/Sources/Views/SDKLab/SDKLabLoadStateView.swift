import SwiftUI
import WebBridgeKit

/// Shown over the lab's call button while its page is loading or could not
/// be reached. The page lives on the website, so a slow or offline device
/// needs to see what is happening instead of an empty area.
struct SDKLabLoadStateView: View {
    let state: SDKLabBridgeHost.LoadState
    let retry: () -> Void

    private var message: String {
        switch state {
        case .loading: return "正在加载体验页面…"
        case .ready: return ""
        case .offline: return "体验页面需要联网"
        case .failed: return "体验页面加载失败"
        }
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: ThemeTokens.CornerRadius.md)
                .fill(Color(ThemeTokens.Color.surfaceElevated))
            HStack(spacing: ThemeTokens.Spacing.sm) {
                if state == .loading { ProgressView() }
                Text(message)
                    .font(.caption)
                    .foregroundColor(Color.appTextSecondary)
                if state != .loading {
                    Button("重试", action: retry)
                        .font(.caption.bold())
                }
            }
            .padding(.horizontal, ThemeTokens.Spacing.md)
        }
        .accessibilityIdentifier("sdkLab.loadState")
    }
}
