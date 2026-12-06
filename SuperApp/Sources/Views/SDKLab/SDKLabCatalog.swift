import Foundation
import WebBridgeKit

/// Version facts the lab stamps onto copied usage text and skill links.
struct SDKLabVersion: Equatable {
    static let skillSite = "https://drel.app"
    static let feedbackURL = URL(string: "https://api.drel.app/api/v1/sdk-feedback")!

    let appVersion: String
    let build: String
    let sdkVersion: String

    static var current: SDKLabVersion {
        let info = Bundle.main.infoDictionary ?? [:]
        return SDKLabVersion(
            appVersion: info["CFBundleShortVersionString"] as? String ?? "?",
            build: info["CFBundleVersion"] as? String ?? "?",
            sdkVersion: DrelWebRuntimeContract.bridgeProtocolVersion
        )
    }

    var userAgentSuffix: String { "sdk=\(sdkVersion) app=\(appVersion)(\(build))" }

    func skillURL(id: String) -> URL {
        URL(string: "\(Self.skillSite)/skills/\(id)?v=\(sdkVersion)")!
    }

    func skillIndexURL(latest: Bool) -> URL {
        URL(string: "\(Self.skillSite)/skills?v=\(latest ? "latest" : sdkVersion)")!
    }
}

/// The delivery surface of one catalogue entry.
enum SDKLabInterfaceKind: String, CaseIterable {
    case javascript = "JS SDK"
    case http = "HTTP API"
    case host = "宿主协议"
}

/// A functional grouping used by the catalogue filters.
enum SDKLabCategory: String, CaseIterable, Identifiable {
    case device = "设备与传感器"
    case interaction = "界面与交互"
    case media = "图片与网页"
    case runtime = "运行环境"
    case notifications = "推送与审批"
    case host = "应用路由与离线"

    var id: String { rawValue }

    /// Lucide id for the category's badge. Every id must exist in the
    /// framework's icon catalog; `SDKLabLogTests` fails the build otherwise.
    var icon: String {
        switch self {
        case .device: return "compass"
        case .interaction: return "square-pen"
        case .media: return "image"
        case .runtime: return "info"
        case .notifications: return "bell"
        case .host: return "link"
        }
    }
}

/// How a host decides whether an action reaches its handler. The catalogue
/// ships these facts; `getCapabilities` supplies the live verdict.
enum SDKLabSupport: Equatable {
    case available
    /// Not reachable in this build; the host answers before the handler runs.
    case unavailable(reason: String)
    case unknown

    var label: String {
        switch self {
        case .available: return "可用"
        case .unavailable(let reason): return reason
        case .unknown: return "按宿主探测"
        }
    }
}

struct SDKLabInterface: Identifiable, Equatable {
    struct Parameter: Equatable {
        let name: String
        let type: String
        let required: Bool
        let defaultValue: String?
        let description: String
        let options: [String]?
    }

    let id: String
    let kind: SDKLabInterfaceKind
    let category: SDKLabCategory
    let name: String
    let symbol: String
    /// Lucide id shown in the directory row and on the detail header.
    let icon: String
    /// How the device card presents this interface.
    let presentation: SDKLabPresentation
    let summary: String
    let version: String
    let hostSupport: String
    let support: SDKLabSupport
    let parameters: [Parameter]
    let outputParameters: [Parameter]
    let eventParameters: [Parameter]
    let returns: String
    let usage: String
    /// The device demo this interface hands off to, when it has one.
    let demo: String?

    /// Default JSON built from the parameter table, ready to edit.
    var sampleParametersJSON: String {
        var object: [String: Any] = [:]
        for parameter in parameters where parameter.required || parameter.defaultValue != nil {
            object[parameter.name] = Self.typedValue(parameter.defaultValue ?? parameter.options?.first ?? "", type: parameter.type)
        }
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return SDKLabJSONNumberFormat.shortestRoundTrip(String(decoding: data, as: UTF8.self))
    }

    /// Schema-declared values keep their JSON type: a boolean leaves as `true`
    /// (not `"true"`) and a number as `0.1`, so a call made with the form's
    /// initial values satisfies a handler's parameter validation.
    static func typedValue(_ raw: String, type: String) -> Any {
        switch type {
        case "boolean": return raw == "true" || raw == "1"
        case "integer": return Int(raw) ?? 0
        case "number": return Double(raw) ?? 0
        default: return raw
        }
    }

    /// Usage text copied to the clipboard, stamped with the running versions.
    func usageText(version: SDKLabVersion) -> String {
        var lines = ["// \(name) (\(id)) — \(summary)"]
        if !parameters.isEmpty {
            lines.append("// 参数")
            for parameter in parameters {
                let fallback = parameter.defaultValue.map { " 默认 \($0)" } ?? ""
                let options = parameter.options.map { " 可选 \($0.joined(separator: "|"))" } ?? ""
                lines.append("//   \(parameter.name): \(parameter.type)\(parameter.required ? " 必填" : "")\(fallback)\(options) — \(parameter.description)")
            }
        }
        lines.append(usage)
        lines.append("// \(version.userAgentSuffix)")
        return lines.joined(separator: "\n")
    }

    /// Output fields returned by the host or the service.
    var outputSchemaFields: [Parameter] { outputParameters }

    /// Event fields delivered while a stream action is running.
    var eventSchemaFields: [Parameter] { eventParameters }
}

/// Why an action is (not) usable in this build, as reported by the host.
struct SDKLabAvailability: Equatable {
    let supported: Bool?
    let declared: Bool?
    let capability: String?
    let appPermission: String?
    let systemPermission: String?
    let requiresUserGesture: Bool?
    let protocolVersion: String?

    init?(info: [String: Any]) {
        guard !info.isEmpty else { return nil }
        supported = info["supported"] as? Bool
        declared = info["declared"] as? Bool
        capability = info["capability"] as? String
        appPermission = info["appPermission"] as? String
        systemPermission = info["systemPermission"] as? String
        requiresUserGesture = info["requiresUserGesture"] as? Bool
        protocolVersion = info["protocol"] as? String
    }

    var isAvailable: Bool { supported ?? false }

    var reason: String {
        if supported == false {
            if declared == false { return "当前页面未声明该能力" }
            if appPermission == "denied" { return "用户拒绝了授权" }
            return "宿主未开放"
        }
        if let systemPermission, ["denied", "restricted"].contains(systemPermission) { return "系统权限 \(systemPermission)" }
        if let capability { return "可用 · \(capability)" }
        return "可用"
    }
}

enum SDKLabCatalog {
    private static let trusted = "已注册的可信网页、签名清单声明、前台用户点击"

    /// Lucide id per catalogue entry, keyed by id so every entry — including
    /// the ones spliced in from `SDKLabCatalog+Media` — is listed in one
    /// place. A missing row yields "" and the guard test fails.
    static let icons: [String: String] = [
        "sensors": "compass",
        "audioLevel": "mic",
        "bluetooth": "bluetooth",
        "getLocation": "map-pin",
        "vibrate": "vibrate",
        "haptic": "hand",
        "share": "share-2",
        "fullscreen": "square-pen",
        "clipboard": "clipboard",
        "addToHomeScreen": "layout-grid",
        "open-web-preview": "app-window",
        "runtime": "info",
        "getCapabilities": "list-checks",
        "push": "send",
        "bark-push": "bell",
        "approval-status": "clock",
        "approval-response": "circle-check",
        "route": "arrow-right",
        "app-link": "external-link",
        "offline": "archive",
        "captureScreenshot": "scan-line",
        "pickImage": "image",
        "pickVideo": "camera"
    ]

    struct InterfaceSpec {
        let id: String
        let kind: SDKLabInterfaceKind
        let category: SDKLabCategory
        let name: String
        let symbol: String
        let summary: String
        let version: String
        let hostSupport: String
        let support: SDKLabSupport
        let parameters: [SDKLabInterface.Parameter]
        let returns: String
        let usage: String
        var demo: String? = nil
        /// Output rows supplied by the entry itself; the shared table wins when it has the id.
        var outputParameters: [SDKLabInterface.Parameter]? = nil
    }

    static func call(_ action: String, _ parameters: String = "{}") -> String {
        "await window.BarkBridge.callNative('\(action)', \(parameters));"
    }

    /// All catalogue entries in browsing order.
    static func interfaces() -> [SDKLabInterface] {
        [
            interface(.init(id: "sensors", kind: .javascript, category: .device, name: "陀螺仪与加速度计", symbol: "sensors",
                      summary: "订阅加速度计或陀螺仪数据流。",
                      version: "Bridge 1.0", hostSupport: "Drel 1.5.0 (130) 起",
                      support: .available, parameters: [
                          parameter("action", .enumeration(["startAccelerometer", "stopAccelerometer", "startGyroscope", "stopGyroscope"]), required: true, default: "startGyroscope", description: "要执行的子操作"),
                          parameter("interval", .number, required: true, default: "0.1", description: "采样间隔（秒）")
                      ], returns: "onAccelerometerChange / onGyroscopeChange 事件；结束时调用对应 stop。",
                      usage: """
                      window.addEventListener('bark_onGyroscopeChange', ({ detail }) => {
                        const { x, y, z } = detail;
                      });
                      await window.BarkBridge.callNative('sensors', {
                        action: 'startGyroscope',
                        interval: 0.05
                      });
                      """, demo: "startGyro")),
            interface(.init(id: "audioLevel", kind: .javascript, category: .device, name: "麦克风音量", symbol: "audioLevel",
                      summary: "订阅实时麦克风音量，只返回 0–1 的音量值。",
                      version: "Bridge 1.0", hostSupport: "TestFlight 1.5.2 (138) 起有记录",
                      support: .available, parameters: [
                          parameter("action", .enumeration(["start", "stop", "setSensitivity"]), required: true, description: "要执行的子操作"),
                          parameter("fps", .integer, default: "30", description: "回调频率，1–30"),
                          parameter("sensitivity", .number, default: "5", description: "灵敏度，0–20")
                      ], returns: "onAudioLevelChange 事件，level 为 0–1；离开时用 action: stop。",
                      usage: call("audioLevel", "{ action: 'start', fps: 30 }"), demo: "startAudio")),
            interface(.init(id: "bluetooth", kind: .javascript, category: .device, name: "蓝牙", symbol: "bluetooth",
                      summary: "读取系统蓝牙状态，扫描附近的低功耗设备。",
                      version: "Bridge 1.0", hostSupport: "Drel 1.5.9 (183) 起",
                      support: bluetoothSupport, parameters: [
                          parameter("action", .enumeration(["getState", "startScan", "stopScan"]), required: true, description: "要执行的子操作")
                      ], returns: "data.available · data.state；扫描时收到 onBluetoothDeviceFound（name · rssi · id）",
                      usage: call("bluetooth", "{ action: 'getState' }"), demo: "bluetoothState")),
            interface(.init(id: "getLocation", kind: .javascript, category: .device, name: "定位", symbol: "getLocation",
                      summary: "获取当前位置。",
                      version: "Bridge 1.0", hostSupport: "Drel 1.5.0 系列",
                      support: .available, parameters: [
                          parameter("accuracy", .enumeration(["best", "high", "medium", "low"]), default: "high", description: "定位精度")
                      ], returns: "data.latitude · data.longitude · data.accuracy",
                      usage: call("getLocation", "{ accuracy: 'high' }"), demo: "getLocation")),
            interface(.init(id: "vibrate", kind: .javascript, category: .interaction, name: "短振动", symbol: "vibrate",
                      summary: "\(trusted)。", version: "Bridge 1.0", hostSupport: "Drel 1.5.0 系列",
                      support: .available, parameters: [],
                      returns: "调用结果", usage: call("vibrate"), demo: "vibrate")),
            interface(.init(id: "haptic", kind: .javascript, category: .interaction, name: "触感反馈", symbol: "haptic",
                      summary: "\(trusted)。", version: "Bridge 1.0", hostSupport: "Drel 1.5.0 系列",
                      support: .available, parameters: [],
                      returns: "调用结果", usage: call("haptic"), demo: "haptic")),
            interface(.init(id: "share", kind: .javascript, category: .interaction, name: "系统分享", symbol: "share",
                      summary: "拉起 iOS 系统分享面板，由用户选择去向。",
                      version: "Bridge 1.0", hostSupport: "Drel 1.5.0 系列",
                      support: .available, parameters: [
                          parameter("text", .string, required: true, default: "这是分享示例", description: "分享文本"),
                          parameter("url", .string, required: true, default: "https://drel.app/", description: "分享 URL"),
                          parameter("iconURL", .string, description: "同源 https 图标地址（可选）")
                      ], returns: "系统分享面板及调用结果",
                      usage: call("share", "{ text: '这是分享示例', url: 'https://drel.app/' }"), demo: "share")),
            interface(.init(id: "fullscreen", kind: .javascript, category: .interaction, name: "当前页面全屏", symbol: "fullscreen",
                      summary: "切换当前页面的宿主导航栏和状态栏。",
                      version: "Bridge 1.0", hostSupport: "Drel 1.5.0 系列",
                      support: .available, parameters: [
                          parameter("enabled", .boolean, required: true, default: "true", description: "进入或退出全屏")
                      ], returns: "data.fullscreen",
                      usage: call("fullscreen", "{ enabled: true }"), demo: "fullscreen")),
            interface(.init(id: "clipboard", kind: .javascript, category: .interaction, name: "剪贴板", symbol: "clipboard",
                      summary: "读写系统剪贴板。",
                      version: "Bridge 1.0", hostSupport: "Drel 1.5.0 系列",
                      support: .available, parameters: [
                          parameter("action", .enumeration(["read", "write"]), required: true, description: "读取或写入"),
                          parameter("text", .string, description: "写入时必填")
                      ], returns: "读取时返回 data.text",
                      usage: call("clipboard", "{ action: 'read' }"), demo: "clipboard")),
            interface(.init(id: "addToHomeScreen", kind: .javascript, category: .interaction, name: "添加到应用页", symbol: "addToHomeScreen",
                      summary: "把已注册应用添加到 Drel 应用页。",
                      version: "Bridge 1.0", hostSupport: "Drel 1.5.0 系列",
                      support: .available, parameters: [
                          parameter("reason", .string, required: true, default: "以后更快打开这个应用", description: "展示给用户的理由")
                      ], returns: "应用加入 Drel 应用页；data：action · appId · name · version · result（added / alreadyPresent）",
                      usage: call("addToHomeScreen", "{ reason: '以后更快打开这个应用' }"), demo: "addToHomeScreen")),
        ] + mediaInterfaces + [
            interface(.init(id: "open-web-preview", kind: .javascript, category: .media, name: "网页预览", symbol: "DrelWebPreview.open()",
                      summary: "在原生半屏或全屏预览中打开网页。",
                      version: "独立 JS 模块 v1", hostSupport: "隔离 QA 已验证",
                      support: .available, parameters: [
                          parameter("url", .string, required: true, default: "https://drel.app/lab/examples/gyro-charge/v1/index.html", description: "要预览的网页地址"),
                          parameter("presentation", .enumeration(["sheet", "fullscreen"]), default: "sheet", description: "展示方式"),
                          parameter("title", .string, description: "标题（可选）")
                      ], returns: "能力查询返回协议及宿主构建；打开后返回 ready / closed / close()。",
                      usage: """
                      import { DrelWebPreview } from './drel-web-preview.v1.js';
                      const caps = await DrelWebPreview.getCapabilities();
                      button.setAttribute(DrelWebPreview.triggerAttribute, '');
                      button.addEventListener('click', async () => {
                        if (!caps.available) return openIframe();
                        const { url } = await requestFreshGrant();
                        await DrelWebPreview.open({ url, presentation: 'sheet' });
                      });
                      """, demo: "openPreview")),
            interface(.init(id: "runtime", kind: .javascript, category: .runtime, name: "运行环境", symbol: "DrelRuntime",
                      summary: "读取 App 版本、构建号、Bridge 版本和离线状态。",
                      version: "运行时字段", hostSupport: "最早版本待核实",
                      support: .unknown, parameters: [],
                      returns: "appVersion · buildNumber · bridgeVersion · isOfflinePackage",
                      usage: "const { appVersion, buildNumber, bridgeVersion, isOfflinePackage } = window.DrelRuntime ?? {};",
                      demo: "runtime")),
            interface(.init(id: "getCapabilities", kind: .javascript, category: .runtime, name: "能力查询", symbol: "getCapabilities",
                      summary: "查询宿主开放范围及当前网页的声明和授权状态。",
                      version: "响应 Schema v1", hostSupport: "App Store 1.5.4 (143)",
                      support: .available, parameters: [],
                      returns: "data.schemaVersion · data.actions[动作名]",
                      usage: """
                      const result = await window.BarkBridge?.callNative('getCapabilities', {});
                      const actions = result?.success ? result.data.actions : {};
                      """, demo: "getCapabilities")),
            interface(.init(id: "push", kind: .http, category: .notifications, name: "发送推送", symbol: "POST /push",
                      summary: "从业务服务发送通知。",
                      version: "Push v2 · Bark 兼容", hostSupport: "Bark 兼容范围 Drel 1.4.x",
                      support: .unknown, parameters: [
                          parameter("device_key", .string, required: true, default: "<本机推送密钥>", description: "接收设备的推送密钥（由本机推送地址自动填入）"),
                          parameter("title", .string, required: true, default: "SDK 体验室测试", description: "标题"),
                          parameter("body", .string, required: true, default: "这条推送由 SDK 体验室发出", description: "正文")
                      ], returns: "HTTP 状态与服务响应",
                      usage: """
                      POST /push
                      Content-Type: application/json

                      { "device_key": "<DEVICE_KEY>",
                        "title": "开发通知",
                        "body": "点击查看示例应用" }
                      """, demo: "push")),
            interface(.init(id: "bark-push", kind: .http, category: .notifications, name: "使用 Bark 地址发送", symbol: "GET /:deviceKey/:title/:body",
                      summary: "面向只需发送普通推送的调用。",
                      version: "Bark 兼容协议", hostSupport: "Drel 1.4.x 兼容范围",
                      support: .unknown, parameters: [
                          parameter("deviceKey", .string, required: true, default: "<本机推送密钥>", description: "接收设备的推送密钥（由本机推送地址自动填入）"),
                          parameter("title", .string, required: true, default: "SDK 体验室测试", description: "标题（页面负责 URL 编码）"),
                          parameter("body", .string, required: true, default: "这条推送由 SDK 体验室发出", description: "正文（页面负责 URL 编码）")
                      ], returns: "HTTP 状态与服务响应",
                      usage: "GET https://api.drel.app/<DEVICE_KEY>/<ENCODED_TITLE>/<ENCODED_BODY>", demo: "barkPush")),
            interface(.init(id: "approval-status", kind: .http, category: .notifications, name: "查询审批状态", symbol: "GET /api/v1/approvals/{requestId}",
                      summary: "查询由 Drel 网关管理的原生审批状态。",
                      version: "Approval v1", hostSupport: "服务端接口",
                      support: .unknown, parameters: [
                          parameter("requestId", .string, required: true, default: "approval-42", description: "审批请求标识"),
                          parameter("Authorization", .string, required: true, default: "Bearer <本机推送密钥>", description: "Bearer 设备密钥（由本机推送地址自动填入）")
                      ], returns: "审批记录与当前状态",
                      usage: """
                      GET https://api.drel.app/api/v1/approvals/approval-42
                      Authorization: Bearer <DEVICE_KEY>
                      """, demo: "approvalStatus")),
            interface(.init(id: "approval-response", kind: .http, category: .notifications, name: "提交审批响应", symbol: "POST /api/v1/approvals/{requestId}/respond",
                      summary: "提交用户选中的审批操作。",
                      version: "Approval v1", hostSupport: "服务端接口",
                      support: .unknown, parameters: [
                          parameter("requestId", .string, required: true, default: "approval-42", description: "审批请求标识"),
                          parameter("actionId", .string, required: true, default: "approve", description: "用户选中的操作"),
                          parameter("expectedRevision", .integer, required: true, default: "1", description: "防止旧页面覆盖新状态"),
                          parameter("values", .string, default: "{}", description: "操作附带的值")
                      ], returns: "更新后的审批状态，或 HTTP 错误",
                      usage: """
                      POST /api/v1/approvals/approval-42/respond
                      Authorization: Bearer <DEVICE_KEY>
                      Content-Type: application/json

                      { "actionId": "approve", "expectedRevision": 1, "values": {} }
                      """, demo: "approvalResponse")),
            interface(.init(id: "route", kind: .host, category: .host, name: "点通知进入应用", symbol: "appId · route · display",
                      summary: "给推送附上路由参数，Drel 检查可信应用和路径后打开对应页。",
                      version: "Push v2 路由", hostSupport: "精确最低构建待核实",
                      support: .unknown, parameters: [
                          parameter("appId", .string, required: true, default: "dev.drel.action-demo", description: "已注册的应用标识"),
                          parameter("route", .string, required: true, default: "/test/actions/v1/index.html", description: "应用内路径"),
                          parameter("params", .string, default: "{}", description: "传给页面的参数"),
                          parameter("display", .enumeration(["sheet", "full"]), default: "full", description: "展示方式")
                      ], returns: "应用打开，或返回未注册、路由不匹配等结果",
                      usage: """
                      {
                        "appId": "com.example.demo",
                        "route": "/reports/42",
                        "display": "full"
                      }
                      """, demo: "route")),
            interface(.init(id: "app-link", kind: .host, category: .host, name: "从外部链接打开应用", symbol: "drel://app",
                      summary: "从其他 App 或网页打开已注册并受信任的 Drel 应用。",
                      version: "外部拉起协议 v1", hostSupport: "Drel 1.4.0 (75)",
                      support: .unknown, parameters: [
                          parameter("app_id", .string, required: true, default: "dev.drel.action-demo", description: "已注册的应用标识"),
                          parameter("route", .string, description: "应用内路径（可选）")
                      ], returns: "宿主解析链接并打开应用或显示失败原因",
                      usage: "drel://app?app_id=com.example.demo&route=%2Freports%2F42", demo: "appLink")),
            interface(.init(id: "offline", kind: .host, category: .host, name: "离线包启动", symbol: "cache.resourceManifestSHA256",
                      summary: "宿主验证签名和资源摘要。通过校验的本地包才能提供强离线启动。",
                      version: "离线包 v1", hostSupport: "精确最低构建待核实",
                      support: .unknown, parameters: [
                          parameter("strategy", .string, default: "manifest", description: "缓存策略"),
                          parameter("persistent", .boolean, default: "true", description: "是否持久保留"),
                          parameter("version", .string, required: true, default: "11", description: "包版本"),
                          parameter("resourceManifestURL", .string, required: true, default: "https://drel.app/<所选应用>/package.json", description: "资源清单地址（由宿主按所选应用填入）"),
                          parameter("resourceManifestSHA256", .string, required: true, default: "<所选应用的清单摘要>", description: "资源清单摘要（由宿主按所选应用填入）")
                      ], returns: "已验证的本地入口，或离线包缺失、校验失败等状态",
                      usage: """
                      {
                        "strategy": "manifest",
                        "persistent": true,
                        "version": "42",
                        "resourceManifestURL": "https://example.com/package.json",
                        "resourceManifestSHA256": "<SHA-256>"
                      }
                      """, demo: "offline")),
        ]
    }

    static func interface(_ spec: InterfaceSpec) -> SDKLabInterface {
        SDKLabInterface(
            id: spec.id, kind: spec.kind, category: spec.category,
            name: spec.name, symbol: spec.symbol,
            icon: icons[spec.id] ?? "",
            presentation: SDKLabPresentation.byInterface[spec.id] ?? .action,
            summary: spec.summary,
            version: spec.version, hostSupport: spec.hostSupport, support: spec.support,
            parameters: spec.parameters,
            outputParameters: Self.outputParameters[spec.id] ?? spec.outputParameters ?? [],
            eventParameters: Self.eventParameters[spec.id] ?? [],
            returns: spec.returns, usage: spec.usage, demo: spec.demo
        )
    }

    private static let outputParameters: [String: [SDKLabInterface.Parameter]] = [
        "sensors": [
            .init(name: "status", type: "string", required: true, defaultValue: nil, description: "started 或 stopped", options: ["started", "stopped"]),
            .init(name: "interval", type: "number", required: true, defaultValue: nil, description: "实际采样间隔（秒）", options: nil)
        ],
        "audioLevel": [
            .init(name: "message", type: "string", required: true, defaultValue: nil, description: "宿主返回的说明", options: nil),
            .init(name: "fps", type: "integer", required: true, defaultValue: nil, description: "实际回调频率", options: nil)
        ],
        "bluetooth": [
            .init(name: "available", type: "boolean", required: true, defaultValue: nil, description: "蓝牙是否可用", options: nil),
            .init(name: "state", type: "string", required: true, defaultValue: nil, description: "系统蓝牙状态", options: ["poweredOn", "poweredOff", "unauthorized", "unknown", "resetting", "unsupported", "unavailable"])
        ],
        "getLocation": [
            .init(name: "latitude", type: "number", required: true, defaultValue: nil, description: "纬度", options: nil),
            .init(name: "longitude", type: "number", required: true, defaultValue: nil, description: "经度", options: nil),
            .init(name: "accuracy", type: "number", required: true, defaultValue: nil, description: "精度（米）", options: nil)
        ],
        "vibrate": [
            .init(name: "duration", type: "integer", required: true, defaultValue: nil, description: "实际执行的振动时长（毫秒，最多 10000）", options: nil)
        ],
        "haptic": [
            .init(name: "style", type: "string", required: true, defaultValue: nil, description: "触感类型", options: ["light", "medium", "heavy", "success", "warning", "error", "selection"])
        ],
        "share": [
            .init(name: "status", type: "string", required: true, defaultValue: nil, description: "宿主回执状态", options: ["opening", "cancelled", "failed"])
        ],
        "fullscreen": [
            .init(name: "fullscreen", type: "boolean", required: true, defaultValue: nil, description: "当前页面是否进入全屏", options: nil)
        ],
        "clipboard": [
            .init(name: "text", type: "string", required: false, defaultValue: nil, description: "读取时返回剪贴板内容", options: nil)
        ],
        "addToHomeScreen": [
            .init(name: "action", type: "string", required: true, defaultValue: nil, description: "固定为 addToHomeScreen", options: ["addToHomeScreen"]),
            .init(name: "appId", type: "string", required: true, defaultValue: nil, description: "被添加的应用标识", options: nil),
            .init(name: "name", type: "string", required: true, defaultValue: nil, description: "被添加的应用名称", options: nil),
            .init(name: "version", type: "string", required: true, defaultValue: nil, description: "应用的离线包版本", options: nil),
            .init(name: "result", type: "string", required: true, defaultValue: nil, description: "added 新加入应用页；alreadyPresent 已在应用页", options: ["added", "alreadyPresent"])
        ],
        "open-web-preview": [
            .init(name: "status", type: "string", required: true, defaultValue: nil, description: "打开结果", options: ["opened", "busy", "indeterminate", "unavailable", "blocked", "gestureRequired"])
        ],
        "runtime": [
            .init(name: "appVersion", type: "string", required: true, defaultValue: nil, description: "Drel 版本", options: nil),
            .init(name: "buildNumber", type: "string", required: true, defaultValue: nil, description: "Drel 构建号", options: nil),
            .init(name: "bridgeVersion", type: "string", required: true, defaultValue: nil, description: "Bridge 协议版本", options: nil),
            .init(name: "isOfflinePackage", type: "boolean", required: true, defaultValue: nil, description: "是否运行在离线包", options: nil)
        ],
        "getCapabilities": [
            .init(name: "schemaVersion", type: "string", required: true, defaultValue: nil, description: "能力快照版本", options: ["1"]),
            .init(name: "actions", type: "object", required: true, defaultValue: nil, description: "按动作名索引的能力快照", options: nil)
        ],
        "push": [
            .init(name: "status", type: "integer", required: true, defaultValue: nil, description: "HTTP 状态码", options: nil),
            .init(name: "body", type: "object", required: true, defaultValue: nil, description: "服务响应体", options: nil)
        ],
        "bark-push": [
            .init(name: "status", type: "integer", required: true, defaultValue: nil, description: "HTTP 状态码", options: nil),
            .init(name: "body", type: "object", required: true, defaultValue: nil, description: "服务响应体", options: nil)
        ],
        "approval-status": [
            .init(name: "state", type: "string", required: true, defaultValue: nil, description: "审批状态", options: ["pending", "approved", "rejected", "cancelled", "expired"]),
            .init(name: "revision", type: "integer", required: true, defaultValue: nil, description: "当前版本", options: nil)
        ],
        "approval-response": [
            .init(name: "state", type: "string", required: true, defaultValue: nil, description: "响应后的审批状态", options: ["approved", "rejected", "cancelled", "expired"]),
            .init(name: "revision", type: "integer", required: true, defaultValue: nil, description: "更新后的版本", options: nil)
        ],
        "route": [
            .init(name: "status", type: "string", required: true, defaultValue: nil, description: "路由结果", options: ["opened", "not_registered", "route_invalid"]),
            .init(name: "screen", type: "string", required: false, defaultValue: nil, description: "实际打开的页面", options: nil)
        ],
        "app-link": [
            .init(name: "status", type: "string", required: true, defaultValue: nil, description: "拉起结果", options: ["opened", "not_registered", "route_invalid"]),
            .init(name: "error", type: "string", required: false, defaultValue: nil, description: "失败原因", options: nil)
        ],
        "offline": [
            .init(name: "source", type: "string", required: true, defaultValue: nil, description: "启动来源", options: ["local_package", "network"]),
            .init(name: "version", type: "string", required: false, defaultValue: nil, description: "本地包版本", options: nil),
            .init(name: "entrypoint", type: "string", required: false, defaultValue: nil, description: "本地入口文件", options: nil)
        ],
    ]

    private static let eventParameters: [String: [SDKLabInterface.Parameter]] = [
        "sensors": [
            .init(name: "x", type: "number", required: true, defaultValue: nil, description: "X 轴角速度", options: nil),
            .init(name: "y", type: "number", required: true, defaultValue: nil, description: "Y 轴角速度", options: nil),
            .init(name: "z", type: "number", required: true, defaultValue: nil, description: "Z 轴角速度", options: nil),
            .init(name: "timestamp", type: "number", required: true, defaultValue: nil, description: "设备时间戳", options: nil)
        ],
        "audioLevel": [
            .init(name: "level", type: "number", required: true, defaultValue: nil, description: "0–1 的音量值", options: nil)
        ],
    ]

    static func parameter(
        _ name: String, _ type: SDKLabParameterType,
        required: Bool = false, default defaultValue: String? = nil, description: String
    ) -> SDKLabInterface.Parameter {
        SDKLabInterface.Parameter(
            name: name, type: type.rawValue, required: required,
            defaultValue: defaultValue, description: description, options: type.options
        )
    }

    /// Parses `getCapabilities` output (`data.actions[action] = {...}`).
    static func availability(fromResult result: Any) -> [String: SDKLabAvailability] {
        guard let dictionary = result as? [String: Any] else { return [:] }
        let data = (dictionary["data"] as? [String: Any]) ?? dictionary
        guard let actions = data["actions"] as? [String: Any] else { return [:] }
        var parsed: [String: SDKLabAvailability] = [:]
        for (action, info) in actions {
            if let info = info as? [String: Any], let availability = SDKLabAvailability(info: info) {
                parsed[action] = availability
            }
        }
        return parsed
    }
}

enum SDKLabParameterType {
    case string
    case boolean
    case integer
    case number
    case enumeration([String])
    /// A number with a fixed set of allowed values (`maxDimension`). The
    /// form offers it as a menu like an enumeration, but it leaves as a JSON
    /// number, which is what the contract declares and the handler validates.
    case integerEnumeration([Int])

    var rawValue: String {
        switch self {
        case .string: return "string"
        case .boolean: return "boolean"
        case .integer: return "integer"
        case .number: return "number"
        case .integerEnumeration: return "integer"
        case .enumeration: return "enum"
        }
    }

    var options: [String]? {
        switch self {
        case .enumeration(let values): return values
        case .integerEnumeration(let values): return values.map(String.init)
        default: return nil
        }
    }
}

/// One skill listed on drel.app.
struct SDKLabRemoteSkill: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    let version: String?
    let summary: String?
    let docUrl: String?
    let install: String?
}

enum SDKLabRemoteSkills {
    static let cacheKey = "sdklab.skills.cache"

    static func decode(_ data: Data) throws -> [SDKLabRemoteSkill] {
        let object = try JSONSerialization.jsonObject(with: data)
        let raw: [Any]
        if let list = object as? [Any] { raw = list }
        else if let dictionary = object as? [String: Any], let list = dictionary["skills"] as? [Any] { raw = list }
        else { raw = [] }
        return raw.compactMap { item in
            guard let dictionary = item as? [String: Any], let id = dictionary["id"] as? String else { return nil }
            return SDKLabRemoteSkill(
                id: id,
                name: dictionary["name"] as? String ?? id,
                version: dictionary["version"] as? String,
                summary: dictionary["summary"] as? String,
                docUrl: dictionary["docUrl"] as? String ?? dictionary["url"] as? String,
                install: dictionary["install"] as? String
            )
        }
    }
}

/// Example web apps the lab links to. They are pages on the website under
/// `/lab/examples/`, so they are updated with the site and use the real SDK
/// from a real origin. One interface can list several.
struct SDKLabExampleApp: Identifiable, Equatable {
    let id: String
    let name: String
    let summary: String
    let url: URL
    let interfaces: [String]
}

enum SDKLabExampleApps {
    private static let base = URL(string: "https://drel.app/lab/examples/")!

    /// Every page lives at `<id>/v1/index.html`, so the id is all an entry
    /// needs to name its page. `SDKLabExampleAppsTests` and
    /// `tools/test-drel-lab-examples.mjs` read this array back from the source
    /// and check each id against the disk; register an example through the
    /// helper so those checks can see it.
    static let all: [SDKLabExampleApp] = [
        example("gyro-charge", "陀螺充能", "轻转手机，在 20 秒内把能量充到 100。", ["sensors"]),
        example("motion-compass", "旋转指针", "把 Z 轴角速度映射到指针，观察转动方向和快慢。", ["sensors"]),
        example("haptic-metronome", "触感节拍器", "跟着节拍点按圆垫，一小节四种触感；每个触感都标着名字。", ["vibrate", "haptic"]),
        example("spot-the-bug", "找不同", "这张订单页有 3 处错误：截图、圈出来，标注好的图片会交回这里。", ["captureScreenshot"]),
        example("clipboard-relay", "剪贴板中转", "写一段文字进系统剪贴板，再读回来，看看是不是原样。", ["clipboard"]),
        example("image-compress", "图片压缩对比", "选一张照片，看压缩后的尺寸、体积和画质。", ["pickImage"]),
        example("where-am-i", "我在哪", "读出当前坐标和精度，不接地图也能看懂离得多准。", ["getLocation"]),
        example("sound-meter", "音量条", "按住圆垫采集麦克风音量，松开就停；柱子越高声音越大。", ["audioLevel"]),
        example("immersive-reading", "沉浸阅读", "读一篇长文，点一下把 Drel 的标题栏收起来，整屏都留给文字。", ["fullscreen"]),
    ]

    static func apps(for interfaceID: String) -> [SDKLabExampleApp] {
        all.filter { $0.interfaces.contains(interfaceID) }
    }

    private static func example(
        _ id: String, _ name: String, _ summary: String, _ interfaces: [String]
    ) -> SDKLabExampleApp {
        SDKLabExampleApp(
            id: id, name: name, summary: summary,
            url: base.appendingPathComponent("\(id)/v1/index.html"),
            interfaces: interfaces
        )
    }
}

