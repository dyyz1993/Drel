import SwiftUI
import WebKit
import WebBridgeKit

/// Release-facing SDK lab: an interface directory, and one page per interface
/// that carries the call, the Schema form, the live device demo, the sanitized
/// request/response and the example apps.
struct SDKLabView: View {
    @StateObject private var viewModel = SDKLabViewModel()
    @State private var shareItem: SDKLabShareItem?
    @State private var feedbackMessage = ""
    @State private var path: [SDKLabRoute] = []
    var onClose: (() -> Void)?

    private enum SDKLabRoute {
        case directory
        case detail
        case examples
        case settings
    }

    var body: some View {
        NavigationView {
            Group {
                if path.last == .detail, let interface = viewModel.selected {
                    SDKLabInterfaceView(viewModel: viewModel, interface: interface)
                } else if path.last == .examples {
                    SDKLabExamplesView()
                } else if path.last == .settings {
                    SDKLabSettingsView(viewModel: viewModel, message: $feedbackMessage, shareItem: $shareItem)
                } else {
                    SDKLabDirectoryView(viewModel: viewModel) { path.append(.detail) }
                }
            }
            .navigationTitle("SDK 体验室")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if path.last != nil {
                        Button {
                            path.removeLast()
                        } label: {
                            HStack(spacing: ThemeTokens.Spacing.xs) {
                                Image(systemName: "chevron.left")
                                Text("返回")
                            }
                        }
                    } else if let onClose {
                        Button(action: onClose) {
                            HStack(spacing: ThemeTokens.Spacing.xs) {
                                Image(systemName: "chevron.left")
                                Text("首页")
                            }
                        }
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button { path.append(.examples) } label: { Label("示例应用", systemImage: "square.grid.2x2") }
                        Button { path.append(.settings) } label: { Label("日志与反馈", systemImage: "doc.text") }
                    } label: {
                        Image(uiImage: LucideIcon.ellipsis.templateImage() ?? UIImage())
                    }
                    .accessibilityLabel("更多")
                }
            }
        }
        .navigationViewStyle(.stack)
        .onAppear { viewModel.refreshCapabilities() }
        .sheet(item: $shareItem) { item in
            ActivityShareSheet(items: [item.url])
        }
    }
}

// MARK: - Directory

private struct SDKLabDirectoryView: View {
    @ObservedObject var viewModel: SDKLabViewModel
    let open: () -> Void

    var body: some View {
        List {
            Section {
                search
                filters
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
            ForEach(grouped, id: \.category) { group in
                Section(group.category.rawValue) {
                    ForEach(group.items) { interface in
                        Button {
                            viewModel.select(interface)
                            open()
                        } label: {
                            SDKLabInterfaceRow(interface: interface)
                        }
                    }
                }
            }
            if viewModel.filtered.isEmpty {
                Text("没有找到接口。可以换个关键词，或清除筛选。")
                    .font(.footnote)
                    .foregroundColor(Color.appTextSecondary)
            }
        }
        .listStyle(.insetGrouped)
        .accessibilityIdentifier("sdkLab.directory")
    }

    private var grouped: [(category: SDKLabCategory, items: [SDKLabInterface])] {
        var order: [SDKLabCategory] = []
        var buckets: [SDKLabCategory: [SDKLabInterface]] = [:]
        for interface in viewModel.filtered {
            if buckets[interface.category] == nil { order.append(interface.category) }
            buckets[interface.category, default: []].append(interface)
        }
        return order.compactMap { category in buckets[category].map { (category, $0) } }
    }

    private var search: some View {
        HStack(spacing: ThemeTokens.Spacing.sm) {
            Image(uiImage: LucideIcon.search.templateImage(pointSize: ThemeTokens.Icons.Sizes.sm) ?? UIImage())
                .renderingMode(.template)
                .foregroundColor(Color.appTextSecondary)
            TextField("搜索接口、符号或分类", text: $viewModel.query)
                .autocorrectionDisabled()
                .accessibilityIdentifier("sdkLab.search")
        }
        .padding(ThemeTokens.Spacing.md)
        .background(Color.appCardBackground, in: RoundedRectangle(cornerRadius: ThemeTokens.CornerRadius.md))
    }

    private var filters: some View {
        HStack(spacing: ThemeTokens.Spacing.sm) {
            Menu {
                Button("全部类型") { viewModel.kind = nil }
                ForEach(SDKLabInterfaceKind.allCases, id: \.rawValue) { kind in
                    Button(kind.rawValue) { viewModel.kind = kind }
                }
            } label: {
                filterLabel(viewModel.kind?.rawValue ?? "全部类型")
            }
            Menu {
                Button("全部分类") { viewModel.category = nil }
                ForEach(SDKLabCategory.allCases) { category in
                    Button(category.rawValue) { viewModel.category = category }
                }
            } label: {
                filterLabel(viewModel.category?.rawValue ?? "全部分类")
            }
            Spacer()
            Text("\(viewModel.filtered.count) 项")
                .font(.caption)
                .foregroundColor(Color.appTextSecondary)
        }
    }

    private func filterLabel(_ title: String) -> some View {
        Text(title)
            .font(.caption)
            .foregroundColor(Color.appPrimary)
            .padding(.horizontal, ThemeTokens.Spacing.sm)
            .padding(.vertical, ThemeTokens.Spacing.xs)
            .background(Color(ThemeTokens.Color.primarySoft), in: Capsule())
    }
}

private struct SDKLabInterfaceRow: View {
    let interface: SDKLabInterface

    var body: some View {
        HStack(spacing: ThemeTokens.Spacing.md) {
            SDKLabIconBadge(lucideId: interface.icon, side: 34)
            VStack(alignment: .leading, spacing: ThemeTokens.Spacing.xxs) {
                Text(interface.name)
                    .font(Font.app(ThemeTokens.Typography.rowTitle))
                    .foregroundColor(Color.appText)
                Text(interface.symbol)
                    .font(Font.app(ThemeTokens.Typography.monospaceMeta))
                    .foregroundColor(Color.appTextSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: ThemeTokens.Spacing.sm)
            Text(interface.support.label)
                .font(.caption2)
                .foregroundColor(Color.appTextSecondary)
            Image(uiImage: LucideIcon.chevronRight.templateImage(pointSize: ThemeTokens.Icons.Sizes.chevron) ?? UIImage())
                .renderingMode(.template)
                .foregroundColor(Color.appTextTertiary)
        }
        .contentShape(Rectangle())
    }
}

/// An interface's Lucide glyph in a rounded tile of the primary soft tint.
struct SDKLabIconBadge: View {
    let lucideId: String
    let side: CGFloat

    var body: some View {
        Image(uiImage: UIImage(lucideId: lucideId) ?? UIImage())
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .foregroundColor(Color.appPrimary)
            .frame(width: side * 0.59, height: side * 0.59)
            .frame(width: side, height: side)
            .background(Color(ThemeTokens.Color.primarySoft), in: RoundedRectangle(cornerRadius: ThemeTokens.CornerRadius.sm))
            .accessibilityHidden(true)
    }
}

// MARK: - Interface detail

private struct SDKLabInterfaceView: View {
    @ObservedObject var viewModel: SDKLabViewModel
    let interface: SDKLabInterface
    @State private var schemaExpanded = false
    @State private var copied: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ThemeTokens.Spacing.lg) {
                header
                callCard
                if interface.demo != nil { deviceCard }
                schemaCard
                compatibilityCard
                ioCard
                if !exampleApps.isEmpty { examplesCard }
            }
            .padding(.horizontal, ThemeTokens.Spacing.screenHorizontal)
            .padding(.top, ThemeTokens.Spacing.md)
            .padding(.bottom, ThemeTokens.Spacing.screenBottom)
        }
        .background(Color.appBackground.ignoresSafeArea())
        .accessibilityIdentifier("sdkLab.interface")
    }

    private var exampleApps: [SDKLabExampleApp] { SDKLabExampleApps.apps(for: interface.id) }

    private var header: some View {
        HStack(alignment: .top, spacing: ThemeTokens.Spacing.md) {
            SDKLabIconBadge(lucideId: interface.icon, side: 52)
            VStack(alignment: .leading, spacing: ThemeTokens.Spacing.xs) {
                Text(interface.name)
                    .font(Font.app(ThemeTokens.Typography.display))
                    .foregroundColor(Color.appText)
                    .accessibilityAddTraits(.isHeader)
                Text(interface.symbol)
                    .font(Font.app(ThemeTokens.Typography.monospaceBody))
                    .foregroundColor(Color.appPrimary)
                Text(interface.summary)
                    .font(Font.app(ThemeTokens.Typography.metadata))
                    .foregroundColor(Color.appTextSecondary)
            }
        }
    }

    private var callCard: some View {
        card {
            HStack {
                Text("调用方式")
                    .font(Font.app(ThemeTokens.Typography.sectionTitle))
                    .foregroundColor(Color.appText)
                Spacer()
                Button {
                    viewModel.copyUsage(for: interface)
                    copied = "已复制调用示例"
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                }
                .font(.caption)
                .accessibilityIdentifier("sdkLab.copyUsage")
            }
            Text(interface.usage)
                .font(Font.app(ThemeTokens.Typography.monospaceBody))
                .foregroundColor(Color.appText)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(ThemeTokens.Spacing.md)
                .background(Color(ThemeTokens.Color.surfaceElevated), in: RoundedRectangle(cornerRadius: ThemeTokens.CornerRadius.md))
            if let copied { Text(copied).font(.caption).foregroundColor(Color.appTextSecondary) }
        }
    }

    private var deviceCard: some View {
        card {
            Text(interface.presentation.cardTitle)
                .font(Font.app(ThemeTokens.Typography.sectionTitle))
                .foregroundColor(Color.appText)
            // The video, microphone, motion and clipboard shapes carry their
            // own controls on the page; a parameter form above them would be
            // a second way to say the same thing.
            if !interface.parameters.isEmpty && interface.presentation.showsParameterForm {
                Text("调用参数")
                    .font(.caption)
                    .foregroundColor(Color.appTextSecondary)
                SDKLabSchemaForm(interface: interface, text: $viewModel.parametersJSON)
                    .onChange(of: viewModel.parametersJSON) { text in
                        viewModel.parametersEdited(text)
                    }
            }
            // The web-preview flow is a multi-step SDK sequence that needs a
            // one-time URL a page cannot mint for itself; the lab runs it
            // against one of its own examples in the host panel instead, and
            // shows the sequence the page would run.
            if interface.demo == "openPreview" {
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
            } else {
                // The real WKWebView. The tap that runs a call is a genuine
                // gesture on the page; the view's height follows the shape so
                // a video can show a picture and a sensor can draw its stream.
                SDKLabCallButton(host: viewModel.host)
                    .frame(height: viewModel.pageHeight)
                    .accessibilityIdentifier("sdkLab.call")
                    .accessibilityLabel(interface.presentation.accessibilityLabel)
                    .overlay {
                        if viewModel.host.loadState != .ready {
                            SDKLabLoadStateView(state: viewModel.host.loadState, retry: viewModel.host.load)
                        }
                    }
            }
            HStack(spacing: ThemeTokens.Spacing.xs) {
                if viewModel.deviceBusy { ProgressView() }
                Text(viewModel.deviceStatus)
                    .font(.caption)
                    .foregroundColor(Color.appTextSecondary)
                Spacer()
            }
            .accessibilityIdentifier("sdkLab.deviceStatus")
            payload(title: "入参", text: viewModel.requestPreview, identifier: "request")
            payload(title: "出参", text: viewModel.deviceOutput, identifier: "response")
        }
    }

    private var schemaCard: some View {
        card {
            DisclosureGroup(isExpanded: $schemaExpanded) {
                Text(SDKLabSchema.text(for: interface))
                    .font(Font.app(ThemeTokens.Typography.monospaceBody))
                    .foregroundColor(Color.appText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(ThemeTokens.Spacing.md)
                    .background(Color(ThemeTokens.Color.surfaceElevated), in: RoundedRectangle(cornerRadius: ThemeTokens.CornerRadius.md))
                Button {
                    UIPasteboard.general.string = SDKLabSchema.text(for: interface)
                    copied = "已复制 Schema"
                } label: {
                    Label("复制 Schema", systemImage: "doc.on.doc")
                }
                .font(.caption)
            } label: {
                Text("接口契约 Schema")
                    .font(Font.app(ThemeTokens.Typography.sectionTitle))
                    .foregroundColor(Color.appText)
            }
        }
    }

    private var compatibilityCard: some View {
        card {
            Text("版本与支持")
                .font(Font.app(ThemeTokens.Typography.sectionTitle))
                .foregroundColor(Color.appText)
            fact("接口类型", interface.kind.rawValue)
            fact("协议 / 模块", interface.version)
            fact("已确认范围", interface.hostSupport)
            fact("当前状态", viewModel.selectedSupport.label)
        }
    }

    private var ioCard: some View {
        card {
            Text("入参与返回")
                .font(Font.app(ThemeTokens.Typography.sectionTitle))
                .foregroundColor(Color.appText)
            if interface.parameters.isEmpty {
                fact("入参", "无需参数")
            } else {
                ForEach(interface.parameters, id: \.name) { parameter in
                    fact(parameter.name, "\(parameter.type)\(parameter.required ? " · 必填" : "") · \(parameter.description)")
                }
            }
            fact("返回", interface.returns)
        }
    }

    private var examplesCard: some View {
        card {
            Text("示例应用")
                .font(Font.app(ThemeTokens.Typography.sectionTitle))
                .foregroundColor(Color.appText)
            ForEach(exampleApps) { app in
                VStack(alignment: .leading, spacing: ThemeTokens.Spacing.xs) {
                    Text(app.name).font(Font.app(ThemeTokens.Typography.rowTitle)).foregroundColor(Color.appText)
                    Text(app.summary).font(.caption).foregroundColor(Color.appTextSecondary)
                    SDKLabExampleButtons(app: app)
                }
                .padding(.vertical, ThemeTokens.Spacing.xs)
            }
        }
    }

    private func payload(title: String, text: String, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: ThemeTokens.Spacing.xs) {
            HStack {
                Text(title).font(.caption).foregroundColor(Color.appTextSecondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = text
                    copied = "已复制\(title)"
                } label: {
                    Label("复制\(title)", systemImage: "doc.on.doc")
                }
                .font(.caption)
                .accessibilityIdentifier("sdkLab.copy\(identifier)")
            }
            Text(text)
                .font(Font.app(ThemeTokens.Typography.monospaceBody))
                .foregroundColor(Color.appText)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(ThemeTokens.Spacing.md)
                .background(Color(ThemeTokens.Color.surfaceElevated), in: RoundedRectangle(cornerRadius: ThemeTokens.CornerRadius.md))
                .accessibilityIdentifier("sdkLab.\(identifier)")
        }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: ThemeTokens.Spacing.md) {
            Text(title)
                .font(.caption)
                .foregroundColor(Color.appTextSecondary)
                .frame(width: 92, alignment: .leading)
            Text(value)
                .font(.caption)
                .foregroundColor(Color.appText)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: ThemeTokens.Spacing.md) {
            content()
        }
        .padding(ThemeTokens.Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.appCardBackground, in: RoundedRectangle(cornerRadius: ThemeTokens.CornerRadius.card))
        .overlay(
            RoundedRectangle(cornerRadius: ThemeTokens.CornerRadius.card)
                .stroke(Color.appSeparator, lineWidth: 1)
        )
    }
}

/// The parameter form generated from the interface's contract.
private struct SDKLabSchemaForm: View {
    let interface: SDKLabInterface
    @Binding var text: String

    /// A boolean is picked, never typed: "0"/"1" in a text field read as a
    /// number and the handler rejects anything but a real boolean.
    private static let booleanChoices = ["false", "true"]

    var body: some View {
        VStack(alignment: .leading, spacing: ThemeTokens.Spacing.sm) {
            ForEach(interface.parameters, id: \.name) { parameter in
                VStack(alignment: .leading, spacing: ThemeTokens.Spacing.xs) {
                    Text("\(parameter.name)\(parameter.required ? " · 必填" : "")")
                        .font(.caption)
                        .foregroundColor(Color.appTextSecondary)
                    let choices = parameter.options ?? (parameter.type == "boolean" ? Self.booleanChoices : nil)
                    if let options = choices {
                        let picker = Picker("", selection: Binding(
                            get: { value(for: parameter) ?? options.first ?? "" },
                            set: { setValue($0, for: parameter) }
                        )) {
                            ForEach(options, id: \.self) { Text($0).tag($0) }
                        }
                        if parameter.type == "boolean" {
                            picker.pickerStyle(.segmented)
                        } else {
                            picker.pickerStyle(.menu)
                        }
                    } else {
                        TextField(parameter.type, text: Binding(
                            get: { value(for: parameter) ?? "" },
                            set: { setValue($0, for: parameter) }
                        ))
                        .font(Font.app(ThemeTokens.Typography.monospaceBody))
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                    }
                }
            }
        }
    }

    private func value(for parameter: SDKLabInterface.Parameter) -> String? {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return parameter.defaultValue }
        guard let raw = object[parameter.name] else { return parameter.defaultValue }
        if parameter.type == "boolean" {
            // A JSON boolean bridges to NSNumber (0/1); only the boolean
            // reading is a valid choice for the segmented control.
            if let bool = raw as? Bool { return bool ? "true" : "false" }
            if let number = raw as? NSNumber { return number == 1 ? "true" : "false" }
            return parameter.defaultValue
        }
        if let number = raw as? NSNumber { return number.stringValue }
        return raw as? String ?? parameter.defaultValue
    }

    private func setValue(_ newValue: String, for parameter: SDKLabInterface.Parameter) {
        var object = (text.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        if parameter.type == "boolean" {
            object[parameter.name] = newValue == "true" || newValue == "1"
        } else if parameter.type == "integer" || parameter.type == "number", let number = Double(newValue) {
            object[parameter.name] = (parameter.type == "integer" ? Int(number) : number) as Any
        } else {
            object[parameter.name] = newValue
        }
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        text = String(decoding: data, as: UTF8.self)
    }
}

/// JSON Schema text for an interface, rendered from the parameter table.
enum SDKLabSchema {
    private static let errorFields: [SDKLabInterface.Parameter] = [
        .init(name: "code", type: "integer", required: true, defaultValue: nil, description: "HTTP 状态码或宿主错误码", options: nil),
        .init(name: "message", type: "string", required: true, defaultValue: nil, description: "错误说明", options: nil),
    ]

    static func text(for interface: SDKLabInterface) -> String {
        var definitions: [String: Any] = [
            "Error": schemaObject(for: errorFields, title: "\(interface.id)Error")
        ]
        definitions["Input"] = schemaObject(for: interface.parameters, title: "\(interface.id)Input")
        definitions["Output"] = schemaObject(for: interface.outputSchemaFields, title: "\(interface.id)Output")
        if !interface.eventSchemaFields.isEmpty {
            definitions["Event"] = schemaObject(for: interface.eventSchemaFields, title: "\(interface.id)Event")
        }

        var rootProperties: [String: Any] = [
            "input": ["$ref": "#/$defs/Input"],
            "output": ["$ref": "#/$defs/Output"],
            "error": ["$ref": "#/$defs/Error"],
        ]
        var rootRequired = ["input", "output", "error"]
        if !interface.eventSchemaFields.isEmpty {
            rootProperties["event"] = ["$ref": "#/$defs/Event"]
            rootRequired.append("event")
        }

        let schema: [String: Any] = [
            "$schema": "https://json-schema.org/draft/2020-12/schema",
            "title": "\(interface.id)Contract",
            "type": "object",
            "properties": rootProperties,
            "required": rootRequired,
            "additionalProperties": false,
            "$defs": definitions,
        ]
        let data = (try? JSONSerialization.data(withJSONObject: schema, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    private static func schemaObject(for fields: [SDKLabInterface.Parameter], title: String) -> [String: Any] {
        var properties: [String: Any] = [:]
        var required: [String] = []
        for field in fields {
            var schemaField: [String: Any] = [:]
            if let options = field.options {
                schemaField["type"] = "string"
                schemaField["enum"] = options
            } else {
                switch field.type {
                case "integer": schemaField["type"] = "integer"
                case "number": schemaField["type"] = "number"
                case "boolean": schemaField["type"] = "boolean"
                case "array": schemaField["type"] = "array"
                case "object": schemaField["type"] = "object"
                default: schemaField["type"] = "string"
                }
            }
            if !field.description.isEmpty { schemaField["description"] = field.description }
            properties[field.name] = schemaField
            if field.required { required.append(field.name) }
        }
        return [
            "title": title,
            "type": "object",
            "properties": properties,
            "required": required,
            "additionalProperties": false,
        ]
    }
}

// MARK: - Examples

private struct SDKLabExamplesView: View {
    var body: some View {
        List {
            ForEach(SDKLabExampleApps.all) { app in
                VStack(alignment: .leading, spacing: ThemeTokens.Spacing.xs) {
                    Text(app.name).font(Font.app(ThemeTokens.Typography.rowTitle))
                    Text(app.summary).font(.caption).foregroundColor(Color.appTextSecondary)
                    SDKLabExampleButtons(app: app)
                }
                .padding(.vertical, ThemeTokens.Spacing.xs)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("示例应用")
    }
}

/// The ways to try one example: the 80% sheet that drags up to full screen,
/// full screen from the start, or the page's own documentation.
private struct SDKLabExampleButtons: View {
    let app: SDKLabExampleApp

    var body: some View {
        HStack(spacing: ThemeTokens.Spacing.sm) {
            Button {
                SDKLabExampleAppOpener.open(app, as: .sheet)
            } label: {
                Label("半屏体验", systemImage: "rectangle.bottomthird.inset.filled")
                    .font(.caption)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("sdkLab.example.sheet.\(app.id)")

            Button {
                SDKLabExampleAppOpener.open(app, as: .fullscreen)
            } label: {
                Label("全屏体验", systemImage: "arrow.up.left.and.arrow.down.right")
                    .font(.caption)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("sdkLab.example.fullscreen.\(app.id)")

            Link(destination: app.url) {
                Label("文档", systemImage: "book").font(.caption)
            }
        }
    }
}

// MARK: - Settings (logs, limit, skills, feedback)

private struct SDKLabSettingsView: View {
    @ObservedObject var viewModel: SDKLabViewModel
    @Binding var message: String
    @Binding var shareItem: SDKLabShareItem?

    var body: some View {
        Form {
            Section {
                HStack { Text("宿主"); Spacer(); Text("\(viewModel.version.appVersion) (\(viewModel.version.build))") }
                HStack { Text("SDK"); Spacer(); Text("v\(viewModel.version.sdkVersion)") }
                Picker("单个载荷上限", selection: Binding(
                    get: { viewModel.logLimitKB },
                    set: { viewModel.setLogLimit(kilobytes: $0) }
                )) {
                    ForEach([4, 8, 16, 32, 64], id: \.self) { Text("\($0) KB").tag($0) }
                }
            }
            Section("调用记录（\(viewModel.logs.count)/\(SDKLabLogStore.maxEntries)）") {
                ForEach(viewModel.logs.reversed()) { entry in
                    SDKLabLogRow(entry: entry)
                }
                if viewModel.logs.isEmpty {
                    Text("调用接口后，入参和出参会显示在这里。")
                        .font(.footnote)
                        .foregroundColor(Color.appTextSecondary)
                }
                Button {
                    shareItem = viewModel.exportURL().map(SDKLabShareItem.init)
                } label: {
                    Label("导出脱敏 JSON", systemImage: "square.and.arrow.up")
                }
                .disabled(viewModel.logs.isEmpty)
                Button(role: .destructive) {
                    viewModel.clearLogs()
                } label: {
                    Label("清空日志", systemImage: "trash")
                }
                .disabled(viewModel.logs.isEmpty)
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
                    .foregroundColor(Color.appTextSecondary)
                ForEach(viewModel.remoteSkills) { skill in
                    VStack(alignment: .leading, spacing: ThemeTokens.Spacing.xs) {
                        HStack {
                            Text(skill.name).font(.body)
                            Spacer()
                            if let version = skill.version {
                                Text(version).font(.caption).foregroundColor(Color.appTextSecondary)
                            }
                        }
                        if let summary = skill.summary {
                            Text(summary).font(.caption).foregroundColor(Color.appTextSecondary)
                        }
                    }
                }
            }
            Section("一键反馈") {
                TextField("补充说明（可选）", text: $message)
                Button {
                    viewModel.sendFeedback(message: message)
                } label: {
                    Label("把当前日志反馈到官方（脱敏、≤64 KB）", systemImage: "paperplane")
                }
                .disabled(viewModel.logs.isEmpty)
                if !viewModel.feedbackStatus.isEmpty {
                    Text(viewModel.feedbackStatus)
                        .font(.footnote)
                        .foregroundColor(Color.appTextSecondary)
                }
            }
        }
        .navigationTitle("日志与反馈")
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
                .font(Font.app(ThemeTokens.Typography.monospaceBody))
                .textSelection(.enabled)
                .foregroundColor(Color.appText)
            HStack {
                Button {
                    UIPasteboard.general.string = entry.payload
                } label: {
                    Label("复制（已脱敏/截断）", systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)
                Spacer()
                if entry.truncated {
                    Text("原始 \(entry.originalBytes) 字节 · sha256 \(entry.sha256.prefix(12))…")
                        .font(.caption2)
                        .foregroundColor(Color.appTextSecondary)
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: ThemeTokens.Spacing.xs) {
                HStack {
                    Text(entry.direction.rawValue)
                        .font(.caption2)
                        .padding(.horizontal, ThemeTokens.Spacing.sm)
                        .padding(.vertical, ThemeTokens.Spacing.xxs)
                        .background(Color(ThemeTokens.Color.surfaceElevated), in: Capsule())
                    Text("\(entry.action) · \(entry.status)")
                        .font(.subheadline)
                        .foregroundColor(Color.appText)
                }
                Text("\(entry.timestamp.formatted(date: .omitted, time: .standard)) · \(entry.originalBytes) 字节\(entry.durationMs.map { " · \($0) ms" } ?? "")")
                    .font(.caption2)
                    .foregroundColor(Color.appTextSecondary)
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
