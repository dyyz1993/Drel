import SwiftUI
import WebKit
import WebBridgeKit

/// Release-facing playground for the native SDK: capability list, in/out
/// logs with a size budget, versioned skill links and one-tap feedback.
struct SDKLabView: View {
    @StateObject private var viewModel = SDKLabViewModel()
    @State private var shareItem: SDKLabShareItem?
    @State private var feedbackMessage = ""

    private var grouped: [(category: String, items: [SDKLabCapability])] {
        var order: [String] = []
        var buckets: [String: [SDKLabCapability]] = [:]
        for capability in viewModel.capabilities {
            if buckets[capability.category] == nil { order.append(capability.category) }
            buckets[capability.category, default: []].append(capability)
        }
        return order.compactMap { category in buckets[category].map { (category, $0) } }
    }

    var body: some View {
        List {
            Section {
                row(title: "宿主", value: "\(viewModel.version.appVersion) (\(viewModel.version.build))")
                row(title: "SDK", value: "v\(viewModel.version.sdkVersion)")
                row(title: "能力", value: "\(viewModel.capabilities.count) 个动作")
                row(title: "载荷上限", value: "\(viewModel.logLimitKB) KB")
                Picker("单个载荷上限", selection: Binding(
                    get: { viewModel.logLimitKB },
                    set: { viewModel.setLogLimit(kilobytes: $0) }
                )) {
                    ForEach([4, 8, 16, 32, 64], id: \.self) { Text("\($0) KB").tag($0) }
                }
            }
            Section("能力 · 按分类") {
                ForEach(grouped, id: \.category) { group in
                    DisclosureGroup("\(group.category)（\(group.items.count)）") {
                        ForEach(group.items) { capability in
                            Button {
                                viewModel.select(capability)
                            } label: {
                                HStack(spacing: 10) {
                                    Circle()
                                        .fill(Color(capability.availability?.isAvailable == true
                                            ? ThemeTokens.Color.primary : ThemeTokens.Color.border))
                                        .frame(width: 10, height: 10)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(capability.displayName)
                                            .font(.body)
                                            .foregroundColor(Color(ThemeTokens.Color.text))
                                        Text("\(capability.id) · \(capability.availability?.reason ?? "检查中")")
                                            .font(.caption)
                                            .foregroundColor(Color(ThemeTokens.Color.textSecondary))
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Section {
                DisclosureGroup("日志（\(viewModel.logs.count)/\(SDKLabLogStore.maxEntries)）") {
                    ForEach(viewModel.logs.reversed()) { entry in
                        SDKLabLogRow(entry: entry)
                    }
                    if viewModel.logs.isEmpty {
                        Text("调用能力后，入参和出参会显示在这里。")
                            .font(.footnote)
                            .foregroundColor(Color(ThemeTokens.Color.textSecondary))
                    }
                    Button {
                        shareItem = viewModel.exportURL().map(SDKLabShareItem.init)
                    } label: {
                        Label { Text("导出脱敏 JSON") } icon: { Image(uiImage: LucideIcon.upload.templateImage(pointSize: ThemeTokens.Icons.Sizes.sm) ?? UIImage()) }
                    }
                    .disabled(viewModel.logs.isEmpty)
                    Button(role: .destructive) {
                        viewModel.clearLogs()
                    } label: {
                        Label { Text("清空日志") } icon: { Image(uiImage: LucideIcon.trash.templateImage(pointSize: ThemeTokens.Icons.Sizes.sm) ?? UIImage()) }
                    }
                    .disabled(viewModel.logs.isEmpty)
                }
            }
            Section("官网 Skill") {
                HStack {
                    Button("拉取 v\(viewModel.version.sdkVersion)") { viewModel.fetchSkills(latest: false) }
                    Spacer()
                    Button("拉取最新") { viewModel.fetchSkills(latest: true) }
                }
                .buttonStyle(.bordered)
                Text(viewModel.remoteStatus)
                    .font(.footnote)
                    .foregroundColor(Color(ThemeTokens.Color.textSecondary))
                ForEach(viewModel.remoteSkills) { skill in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(skill.name).font(.body)
                            Spacer()
                            if let version = skill.version {
                                Text(version).font(.caption).foregroundColor(Color(ThemeTokens.Color.textSecondary))
                            }
                            if let install = skill.install, !install.isEmpty {
                                Button {
                                    UIPasteboard.general.string = install
                                } label: {
                                    Image(uiImage: LucideIcon.copy.templateImage(pointSize: ThemeTokens.Icons.Sizes.sm) ?? UIImage())
                                }
                            }
                        }
                        if let summary = skill.summary {
                            Text(summary).font(.caption).foregroundColor(Color(ThemeTokens.Color.textSecondary))
                        }
                    }
                }
            }
            Section("一键反馈") {
                TextField("补充说明（可选）", text: $feedbackMessage)
                Button {
                    viewModel.sendFeedback(message: feedbackMessage)
                } label: {
                    Label { Text("把当前日志反馈到官方（脱敏、≤64 KB）") } icon: { Image(uiImage: LucideIcon.send.templateImage(pointSize: ThemeTokens.Icons.Sizes.sm) ?? UIImage()) }
                }
                .disabled(viewModel.logs.isEmpty)
                if !viewModel.feedbackStatus.isEmpty {
                    Text(viewModel.feedbackStatus)
                        .font(.footnote)
                        .foregroundColor(Color(ThemeTokens.Color.textSecondary))
                }
            }
        }
        .navigationTitle("SDK 能力调试")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    viewModel.refreshCapabilities()
                } label: {
                    Image(uiImage: LucideIcon.refresh.templateImage() ?? UIImage())
                }
                .accessibilityLabel("刷新能力状态")
            }
        }
        .sheet(item: Binding(
            get: { viewModel.selected },
            set: { if $0 == nil { viewModel.selectedID = nil } }
        )) { capability in
            SDKLabCapabilitySheet(viewModel: viewModel, capability: capability)
        }
        .sheet(item: $shareItem) { item in
            ActivityShareSheet(items: [item.url])
        }
        .onAppear { viewModel.refreshCapabilities() }
    }

    private func row(title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundColor(Color(ThemeTokens.Color.textSecondary)).font(.footnote)
        }
    }
}

struct SDKLabShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

/// Collapsed by default; expanding never shows more than the stored budget.
private struct SDKLabLogRow: View {
    let entry: SDKLabLogEntry

    var body: some View {
        DisclosureGroup {
            Text(entry.payload)
                .font(.system(.caption2, design: .monospaced))
                .textSelection(.enabled)
                .foregroundColor(Color(ThemeTokens.Color.text))
            HStack {
                Button {
                    UIPasteboard.general.string = entry.payload
                } label: {
                    Label { Text("复制（已脱敏/截断）") } icon: { Image(uiImage: LucideIcon.copy.templateImage(pointSize: ThemeTokens.Icons.Sizes.sm) ?? UIImage()) }
                }
                .buttonStyle(.bordered)
                Spacer()
                if entry.truncated {
                    Text("原始 \(entry.originalBytes) 字节 · sha256 \(entry.sha256.prefix(12))…")
                        .font(.caption2)
                        .foregroundColor(Color(ThemeTokens.Color.textSecondary))
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(entry.direction.rawValue)
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color(ThemeTokens.Color.surfaceElevated))
                    .cornerRadius(6)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(entry.action) · \(entry.status)")
                        .font(.subheadline)
                        .foregroundColor(Color(ThemeTokens.Color.text))
                    Text("\(timeFormatter.string(from: entry.timestamp)) · \(entry.originalBytes) 字节\(entry.durationMs.map { " · \($0) ms" } ?? "")")
                        .font(.caption2)
                        .foregroundColor(Color(ThemeTokens.Color.textSecondary))
                }
            }
        }
    }

    private var timeFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }
}

private struct SDKLabCapabilitySheet: View {
    @ObservedObject var viewModel: SDKLabViewModel
    let capability: SDKLabCapability
    @Environment(\.dismiss) private var dismiss
    @State private var copied: String?

    var body: some View {
        NavigationView {
            Form {
                Section {
                    Text(capability.summary).font(.footnote)
                    Text("状态：\(capability.availability?.reason ?? "检查中")")
                        .font(.footnote)
                        .foregroundColor(Color(ThemeTokens.Color.textSecondary))
                    if !capability.requiredPermissions.isEmpty {
                        Text("需要能力：\(capability.requiredPermissions.joined(separator: ", "))")
                            .font(.footnote)
                            .foregroundColor(Color(ThemeTokens.Color.textSecondary))
                    }
                }
                Section("调用") {
                    TextEditor(text: $viewModel.parametersJSON)
                        .font(.system(.caption, design: .monospaced))
                        .frame(minHeight: 96)
                        .disableAutocorrection(true)
                        .onChange(of: viewModel.parametersJSON) { _ in viewModel.armSelected() }
                    SDKLabCallButton(host: viewModel.host)
                        .frame(height: 44)
                    Text("点按钮才算一次可信手势；需要手势或授权的能力，用「立即调用」会被拒绝，和网页里一样。")
                        .font(.caption2)
                        .foregroundColor(Color(ThemeTokens.Color.textSecondary))
                }
                Section("用法") {
                    Text(capability.usageText(version: viewModel.version))
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                    Button {
                        viewModel.copyUsage(for: capability)
                        copied = "用法已复制（含版本）"
                    } label: {
                        Label { Text("复制用法") } icon: { Image(uiImage: LucideIcon.copy.templateImage(pointSize: ThemeTokens.Icons.Sizes.sm) ?? UIImage()) }
                    }
                }
                Section("Skill") {
                    Text(viewModel.version.skillURL(id: capability.id).absoluteString)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                    Button {
                        viewModel.copySkillURL(for: capability)
                        copied = "Skill 地址已复制（v\(viewModel.version.sdkVersion)）"
                    } label: {
                        Label { Text("复制 Skill 地址") } icon: { Image(uiImage: LucideIcon.share.templateImage(pointSize: ThemeTokens.Icons.Sizes.sm) ?? UIImage()) }
                    }
                    if let copied {
                        Text(copied).font(.caption).foregroundColor(Color(ThemeTokens.Color.textSecondary))
                    }
                }
            }
            .navigationTitle(capability.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

/// The real WKWebView: only its "调用" button is visible, so the tap that
/// runs the call is a genuine gesture on the page.
private struct SDKLabCallButton: UIViewRepresentable {
    let host: SDKLabBridgeHost

    func makeUIView(context: Context) -> WKWebView { host.webView }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

private struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
