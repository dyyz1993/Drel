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
            object[parameter.name] = parameter.defaultValue ?? ""
        }
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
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

    private struct InterfaceSpec {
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
    }

    private static func call(_ action: String, _ parameters: String = "{}") -> String {
        "await window.BarkBridge.callNative('\(action)', \(parameters));"
    }

    /// All catalogue entries in browsing order.
    static func interfaces() -> [SDKLabInterface] {
        [
            interface(.init(id: "sensors", kind: .javascript, category: .device, name: "陀螺仪与加速度计", symbol: "sensors",
                      summary: "订阅加速度计或陀螺仪数据流。",
                      version: "Bridge 1.0", hostSupport: "Drel 1.5.0 (130) 起",
                      support: .available, parameters: [
                          parameter("action", .enumeration(["startAccelerometer", "stopAccelerometer", "startGyroscope", "stopGyroscope"]), required: true, description: "要执行的子操作"),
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
                      summary: "读取系统蓝牙状态。",
                      version: "Bridge 1.0", hostSupport: "Drel Store 未开放",
                      support: .unavailable(reason: "宿主未开放"), parameters: [
                          parameter("action", .enumeration(["getState", "startScan", "stopScan"]), required: true, description: "要执行的子操作")
                      ], returns: "data.available · data.state",
                      usage: call("bluetooth", "{ action: 'getState' }"), demo: "bluetoothState")),
            interface(.init(id: "getLocation", kind: .javascript, category: .device, name: "定位", symbol: "getLocation",
                      summary: "获取当前位置。",
                      version: "Bridge 1.0", hostSupport: "Drel 1.5.0 系列",
                      support: .available, parameters: [
                          parameter("accuracy", .enumeration(["best", "high", "medium", "low"]), default: "high", description: "定位精度")
                      ], returns: "data.latitude · data.longitude · data.accuracy",
                      usage: call("getLocation", "{ accuracy: 'high' }"))),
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
                          parameter("text", .string, description: "分享文本"),
                          parameter("url", .string, description: "分享 URL"),
                          parameter("image", .string, description: "Base64 图片")
                      ], returns: "系统分享面板及调用结果",
                      usage: call("share", "{ text: '这是分享示例' }"))),
            interface(.init(id: "fullscreen", kind: .javascript, category: .interaction, name: "当前页面全屏", symbol: "fullscreen",
                      summary: "切换当前页面的宿主导航栏和状态栏。",
                      version: "Bridge 1.0", hostSupport: "Drel 1.5.0 系列",
                      support: .available, parameters: [
                          parameter("enabled", .boolean, required: true, description: "进入或退出全屏")
                      ], returns: "data.fullscreen",
                      usage: call("fullscreen", "{ enabled: true }"))),
            interface(.init(id: "clipboard", kind: .javascript, category: .interaction, name: "剪贴板", symbol: "clipboard",
                      summary: "读写系统剪贴板。",
                      version: "Bridge 1.0", hostSupport: "Drel 1.5.0 系列",
                      support: .available, parameters: [
                          parameter("action", .enumeration(["read", "write"]), required: true, description: "读取或写入"),
                          parameter("text", .string, description: "写入时必填")
                      ], returns: "读取时返回 data.text",
                      usage: call("clipboard", "{ action: 'read' }"))),
            interface(.init(id: "addToHomeScreen", kind: .javascript, category: .interaction, name: "添加到应用页", symbol: "addToHomeScreen",
                      summary: "把已注册应用添加到 Drel 应用页。",
                      version: "Bridge 1.0", hostSupport: "Drel 1.5.0 系列",
                      support: .available, parameters: [
                          parameter("reason", .string, required: true, description: "展示给用户的理由")
                      ], returns: "宿主展示添加流程及结果",
                      usage: call("addToHomeScreen", "{ reason: '以后更快打开这个应用' }"))),
            interface(.init(id: "pickImage", kind: .javascript, category: .media, name: "选择图片 / 拍照", symbol: "pickImage",
                      summary: "从相册选图或拍照，在本机压缩。",
                      version: "Media Pick v1", hostSupport: "开发分支 1.5.8 候选",
                      support: .unavailable(reason: "构建未开放"), parameters: [
                          parameter("source", .enumeration(["library", "camera"]), default: "library", description: "来源"),
                          parameter("maxCount", .integer, default: "1", description: "相册 1–9"),
                          parameter("maxDimension", .enumeration(["0", "1280", "1920", "2560"]), default: "1920", description: "最长边像素"),
                          parameter("format", .enumeration(["jpeg", "png", "heic", "webp"]), default: "jpeg", description: "输出格式")
                      ], returns: "data.files[]：临时 URL、尺寸、大小和过期时间",
                      usage: call("pickImage", "{ source: 'library', maxCount: 1, maxDimension: 1920, format: 'jpeg' }"))),
            interface(.init(id: "open-web-preview", kind: .javascript, category: .media, name: "网页预览", symbol: "DrelWebPreview.open()",
                      summary: "在原生半屏或全屏预览中打开网页。",
                      version: "独立 JS 模块 v1", hostSupport: "隔离 QA 已验证",
                      support: .unavailable(reason: "隔离验证"), parameters: [
                          parameter("url", .string, required: true, description: "一次性预览地址"),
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
                      """)),
            interface(.init(id: "runtime", kind: .javascript, category: .runtime, name: "运行环境", symbol: "DrelRuntime",
                      summary: "读取 App 版本、构建号、Bridge 版本和离线状态。",
                      version: "运行时字段", hostSupport: "最早版本待核实",
                      support: .unknown, parameters: [],
                      returns: "appVersion · buildNumber · bridgeVersion · isOfflinePackage",
                      usage: "const { appVersion, buildNumber, bridgeVersion, isOfflinePackage } = window.DrelRuntime ?? {};")),
            interface(.init(id: "getCapabilities", kind: .javascript, category: .runtime, name: "能力查询", symbol: "getCapabilities",
                      summary: "查询宿主开放范围及当前网页的声明和授权状态。",
                      version: "响应 Schema v1", hostSupport: "App Store 1.5.4 (143)",
                      support: .available, parameters: [],
                      returns: "data.schemaVersion · data.actions[动作名]",
                      usage: """
                      const result = await window.BarkBridge?.callNative('getCapabilities', {});
                      const actions = result?.success ? result.data.actions : {};
                      """)),
            interface(.init(id: "push", kind: .http, category: .notifications, name: "发送推送", symbol: "POST /push",
                      summary: "从业务服务发送通知。",
                      version: "Push v2 · Bark 兼容", hostSupport: "Bark 兼容范围 Drel 1.4.x",
                      support: .unknown, parameters: [
                          parameter("device_key", .string, required: true, description: "接收设备的推送密钥"),
                          parameter("title", .string, required: true, description: "标题"),
                          parameter("body", .string, required: true, description: "正文")
                      ], returns: "HTTP 状态与服务响应",
                      usage: """
                      POST /push
                      Content-Type: application/json

                      { "device_key": "<DEVICE_KEY>",
                        "title": "开发通知",
                        "body": "点击查看示例应用" }
                      """)),
            interface(.init(id: "bark-push", kind: .http, category: .notifications, name: "使用 Bark 地址发送", symbol: "GET /:deviceKey/:title/:body",
                      summary: "面向只需发送普通推送的调用。",
                      version: "Bark 兼容协议", hostSupport: "Drel 1.4.x 兼容范围",
                      support: .unknown, parameters: [
                          parameter("deviceKey", .string, required: true, description: "接收设备的推送密钥"),
                          parameter("title", .string, required: true, description: "URL 编码后的标题"),
                          parameter("body", .string, required: true, description: "URL 编码后的正文")
                      ], returns: "HTTP 状态与服务响应",
                      usage: "GET https://api.drel.app/<DEVICE_KEY>/<ENCODED_TITLE>/<ENCODED_BODY>")),
            interface(.init(id: "approval-status", kind: .http, category: .notifications, name: "查询审批状态", symbol: "GET /api/v1/approvals/{requestId}",
                      summary: "查询由 Drel 网关管理的原生审批状态。",
                      version: "Approval v1", hostSupport: "服务端接口",
                      support: .unknown, parameters: [
                          parameter("requestId", .string, required: true, description: "审批请求标识"),
                          parameter("Authorization", .string, required: true, description: "Bearer 设备密钥")
                      ], returns: "审批记录与当前状态",
                      usage: """
                      GET https://api.drel.app/api/v1/approvals/approval-42
                      Authorization: Bearer <DEVICE_KEY>
                      """)),
            interface(.init(id: "approval-response", kind: .http, category: .notifications, name: "提交审批响应", symbol: "POST /api/v1/approvals/{requestId}/respond",
                      summary: "提交用户选中的审批操作。",
                      version: "Approval v1", hostSupport: "服务端接口",
                      support: .unknown, parameters: [
                          parameter("requestId", .string, required: true, description: "审批请求标识"),
                          parameter("actionId", .string, required: true, description: "用户选中的操作"),
                          parameter("expectedRevision", .integer, required: true, description: "防止旧页面覆盖新状态"),
                          parameter("values", .string, default: "{}", description: "操作附带的值")
                      ], returns: "更新后的审批状态，或 HTTP 错误",
                      usage: """
                      POST /api/v1/approvals/approval-42/respond
                      Authorization: Bearer <DEVICE_KEY>
                      Content-Type: application/json

                      { "actionId": "approve", "expectedRevision": 1, "values": {} }
                      """)),
            interface(.init(id: "route", kind: .host, category: .host, name: "点通知进入应用", symbol: "appId · route · display",
                      summary: "给推送附上路由参数，Drel 检查可信应用和路径后打开对应页。",
                      version: "Push v2 路由", hostSupport: "精确最低构建待核实",
                      support: .unknown, parameters: [
                          parameter("appId", .string, required: true, description: "已注册的应用标识"),
                          parameter("route", .string, required: true, description: "应用内路径"),
                          parameter("params", .string, default: "{}", description: "传给页面的参数"),
                          parameter("display", .enumeration(["sheet", "full"]), default: "full", description: "展示方式")
                      ], returns: "应用打开，或返回未注册、路由不匹配等结果",
                      usage: """
                      {
                        "appId": "com.example.demo",
                        "route": "/reports/42",
                        "display": "full"
                      }
                      """)),
            interface(.init(id: "app-link", kind: .host, category: .host, name: "从外部链接打开应用", symbol: "drel://app",
                      summary: "从其他 App 或网页打开已注册并受信任的 Drel 应用。",
                      version: "外部拉起协议 v1", hostSupport: "Drel 1.4.0 (75)",
                      support: .unknown, parameters: [
                          parameter("app_id", .string, required: true, description: "已注册的应用标识"),
                          parameter("route", .string, description: "应用内路径（可选）")
                      ], returns: "宿主解析链接并打开应用或显示失败原因",
                      usage: "drel://app?app_id=com.example.demo&route=%2Freports%2F42")),
            interface(.init(id: "offline", kind: .host, category: .host, name: "离线包启动", symbol: "cache.resourceManifestSHA256",
                      summary: "宿主验证签名和资源摘要。通过校验的本地包才能提供强离线启动。",
                      version: "离线包 v1", hostSupport: "精确最低构建待核实",
                      support: .unknown, parameters: [
                          parameter("strategy", .string, default: "manifest", description: "缓存策略"),
                          parameter("persistent", .boolean, default: "true", description: "是否持久保留"),
                          parameter("version", .string, required: true, description: "包版本"),
                          parameter("resourceManifestURL", .string, required: true, description: "资源清单地址"),
                          parameter("resourceManifestSHA256", .string, required: true, description: "资源清单摘要")
                      ], returns: "已验证的本地入口，或离线包缺失、校验失败等状态",
                      usage: """
                      {
                        "strategy": "manifest",
                        "persistent": true,
                        "version": "42",
                        "resourceManifestURL": "https://example.com/package.json",
                        "resourceManifestSHA256": "<SHA-256>"
                      }
                      """)),
        ]
    }

    private static func interface(_ spec: InterfaceSpec) -> SDKLabInterface {
        SDKLabInterface(
            id: spec.id, kind: spec.kind, category: spec.category,
            name: spec.name, symbol: spec.symbol, summary: spec.summary,
            version: spec.version, hostSupport: spec.hostSupport, support: spec.support,
            parameters: spec.parameters,
            outputParameters: Self.outputParameters[spec.id] ?? [],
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
            .init(name: "duration", type: "integer", required: true, defaultValue: nil, description: "振动时长（毫秒）", options: nil)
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
            .init(name: "status", type: "string", required: true, defaultValue: nil, description: "添加流程状态", options: ["added", "cancelled", "failed"])
        ],
        "pickImage": [
            .init(name: "files", type: "array", required: true, defaultValue: nil, description: "图片文件列表", options: nil),
            .init(name: "taskId", type: "string", required: true, defaultValue: nil, description: "本次任务标识", options: nil)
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

    private static func parameter(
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

    var rawValue: String {
        switch self {
        case .string: return "string"
        case .boolean: return "boolean"
        case .integer: return "integer"
        case .number: return "number"
        case .enumeration: return "enum"
        }
    }

    var options: [String]? {
        if case .enumeration(let values) = self { return values }
        return nil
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

/// Example web apps shipped with the lab. One interface can list several.
struct SDKLabExampleApp: Identifiable, Equatable {
    let id: String
    let name: String
    let summary: String
    let url: URL
    let html: String
    let interfaces: [String]

    /// Writes the bundled preview HTML to a temporary file so the release
    /// build can still open it with the host browser.
    func previewURL() -> URL? {
        let fileName = "sdk-lab-\(id).html"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        do {
            try html.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}

enum SDKLabExampleApps {
    static let all: [SDKLabExampleApp] = [
        SDKLabExampleApp(
            id: "gyro-charge", name: "陀螺充能",
            summary: "轻转手机，在 20 秒内把能量充到 100。",
            url: URL(string: "https://drel.app/sdk/examples/gyro-charge/v1/")!,
            html: Self.gyroChargeHTML,
            interfaces: ["sensors"]
        ),
        SDKLabExampleApp(
            id: "motion-compass", name: "旋转指针",
            summary: "把 Z 轴角速度映射到指针，观察转动方向和快慢。",
            url: URL(string: "https://drel.app/sdk/demos/motion-compass/v1/")!,
            html: Self.motionCompassHTML,
            interfaces: ["sensors"]
        ),
    ]

    static func apps(for interfaceID: String) -> [SDKLabExampleApp] {
        all.filter { $0.interfaces.contains(interfaceID) }
    }

    private static let gyroChargeHTML = """
    <!doctype html>
    <html lang="zh-CN">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1">
    <title>陀螺充能</title>
    <style>
    body { margin:0; font:16px -apple-system,BlinkMacSystemFont,sans-serif; background:#f7f8fc; color:#1d2033; }
    .wrap { padding:24px 20px; }
    h1 { font-size:24px; margin:0 0 8px; }
    p { margin:0 0 16px; color:#61667e; line-height:1.5; }
    .bar { height:10px; background:#e7e9f4; border-radius:6px; overflow:hidden; }
    .bar span { display:block; height:100%; width:0; background:linear-gradient(90deg,#5147c9,#2b9b86); transition:width .15s; }
    button { margin-top:18px; width:100%; height:44px; border:0; border-radius:10px; background:#5147c9; color:#fff; font-size:15px; font-weight:600; }
    .tip { margin-top:12px; font-size:12px; color:#61667e; }
    </style>
    </head>
    <body>
    <div class="wrap">
    <h1>陀螺充能</h1>
    <p>轻转手机，把能量充到 100。</p>
    <div class="bar"><span id="fill"></span></div>
    <button id="charge">手动充能</button>
    <div class="tip">示例应用 · 原生半屏</div>
    </div>
    <script>
    const fill = document.getElementById('fill');
    let value = 0;
    document.getElementById('charge').addEventListener('click', () => {
      value = Math.min(100, value + 10);
      fill.style.width = value + '%';
    });
    </script>
    </body>
    </html>
    """

    private static let motionCompassHTML = """
    <!doctype html>
    <html lang="zh-CN">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1">
    <title>旋转指针</title>
    <style>
    body { margin:0; font:16px -apple-system,BlinkMacSystemFont,sans-serif; background:#f7f8fc; color:#1d2033; }
    .wrap { padding:24px 20px; text-align:center; }
    h1 { font-size:24px; margin:0 0 8px; }
    p { margin:0 0 16px; color:#61667e; line-height:1.5; }
    .dial { position:relative; width:110px; height:110px; margin:0 auto 12px; border:1px solid #ddd7f5; border-radius:50%; background:repeating-conic-gradient(from -3deg,#d8d0f1 0 1deg,transparent 1deg 15deg),#f1edfc; }
    .needle { position:absolute; left:50%; top:50%; width:3px; height:38px; background:#6553d1; transform-origin:50% 100%; transform:translate(-50%,-100%) rotate(0deg); transition:transform .12s; }
    button { margin-top:12px; width:100%; height:44px; border:0; border-radius:10px; background:#5147c9; color:#fff; font-size:15px; font-weight:600; }
    .tip { margin-top:12px; font-size:12px; color:#61667e; }
    </style>
    </head>
    <body>
    <div class="wrap">
    <h1>旋转指针</h1>
    <p>左右转动手机，观察指针方向。</p>
    <div class="dial"><div class="needle" id="needle"></div></div>
    <button id="rotate">手动转动</button>
    <div class="tip">示例应用 · 原生半屏</div>
    </div>
    <script>
    const needle = document.getElementById('needle');
    let angle = 0;
    document.getElementById('rotate').addEventListener('click', () => {
      angle = (angle + 30) % 360;
      needle.style.transform = 'translate(-50%,-100%) rotate(' + angle + 'deg)';
    });
    </script>
    </body>
    </html>
    """
}
