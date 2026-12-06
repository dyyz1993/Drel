import SwiftUI
import WebBridgeKit

/// The open-web-preview entry's device card. The real flow is a multi-step
/// SDK sequence (capabilities → arm a gesture → mint a one-time URL → open)
/// that needs a grant a page cannot mint by itself, so the lab runs it
/// against one of its own examples in the host panel and shows the sequence.
struct SDKLabPreviewFlowCard: View {
    var body: some View {
        Button {
            if let example = SDKLabExampleApps.all.first {
                SDKLabExampleAppOpener.open(example, as: .sheet)
            }
        } label: {
            Label("半屏打开示例页", systemImage: "rectangle.bottomhalf.inset.filled")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .accessibilityIdentifier("sdkLab.call")
        Text("""
        // 1. 取能力：宿主是否支持、协议版本
        const caps = await DrelWebPreview.getCapabilities();
        // 2. 把触发属性挂到按钮上（宿主只认用户手势）
        button.setAttribute(DrelWebPreview.triggerAttribute, '');
        // 3. 用户点按钮时，向业务服务换一次性 URL，再打开
        button.addEventListener('click', async () => {
          const { url } = await requestFreshGrant();
          await DrelWebPreview.open({ url, presentation: 'sheet' });
        });
        """)
        .font(Font.app(ThemeTokens.Typography.monospaceBody))
        .foregroundColor(Color.appText)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(ThemeTokens.Spacing.md)
        .background(Color(ThemeTokens.Color.surfaceElevated), in: RoundedRectangle(cornerRadius: ThemeTokens.CornerRadius.md))
    }
}
