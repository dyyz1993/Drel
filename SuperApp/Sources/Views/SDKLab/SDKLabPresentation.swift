import Foundation

/// How the device card presents an interface: one shape per kind of thing
/// the interface does, so a video shows a picture, a microphone shows a
/// level, a sensor draws its stream — instead of every interface looking
/// like the same "调用" button.
enum SDKLabPresentation: String, CaseIterable {
    /// A video picker: plays the chosen file and lists its dimensions.
    case video
    /// A microphone level: hold-to-record button, live waveform, numeric level.
    case audio
    /// A motion stream: draws x / y / z live and starts on its own.
    case sensor
    /// A screenshot with the annotation editor; shows the returned image.
    case capture
    /// An image picker: shows the chosen picture and its dimensions.
    case image
    /// A location fix: coordinates and accuracy, no map.
    case location
    /// A Bluetooth scan: the adapter state and the devices found nearby.
    case bluetooth
    /// A clipboard: read and write buttons with the text in between.
    case clipboard
    /// A server endpoint: shows the HTTP status line and body.
    case http
    /// A host protocol: "在 Drel 里打开" hands off to the app itself.
    case host
    /// Everything else: one 调用 button, a parameter form, the result.
    case action

    /// Which entries use this shape, so a new interface cannot ship without
    /// choosing one (`SDKLabVerdictTests` pins the table below).
    static let byInterface: [String: SDKLabPresentation] = [
        "pickVideo": .video,
        "audioLevel": .audio,
        "sensors": .sensor,
        "captureScreenshot": .capture,
        "pickImage": .image,
        "getLocation": .location,
        "bluetooth": .bluetooth,
        "clipboard": .clipboard,
        "push": .http,
        "bark-push": .http,
        "approval-status": .http,
        "approval-response": .http,
        "route": .host,
        "app-link": .host,
        "offline": .host,
        "vibrate": .action,
        "haptic": .action,
        "share": .action,
        "fullscreen": .action,
        "addToHomeScreen": .action,
        "open-web-preview": .action,
        "runtime": .action,
        "getCapabilities": .action
    ]

    /// Height of the page's web view for this shape, in points. A shape that
    /// shows a picture, a waveform or a stream needs the room; a plain call
    /// is one 44pt button.
    var pageHeight: CGFloat {
        switch self {
        case .video: return 320
        case .audio: return 260
        case .sensor: return 300
        case .capture: return 200
        case .image: return 280
        case .location: return 150
        case .bluetooth: return 300
        case .clipboard: return 210
        case .http: return 200
        case .host: return 110
        case .action: return 44
        }
    }

    /// Whether the device card shows the parameter form above the page. The
    /// shapes whose page carries its own controls do not need a second one.
    var showsParameterForm: Bool {
        switch self {
        case .video, .audio, .sensor, .capture, .image, .location, .bluetooth, .clipboard, .host:
            return false
        case .http, .action:
            return true
        }
    }

    /// What the page's web view is announced as to VoiceOver.
    var accessibilityLabel: String {
        switch self {
        case .video: return "选择并播放视频"
        case .audio: return "麦克风音量，按住录音"
        case .sensor: return "实时传感器数据"
        case .capture: return "截图并标注"
        case .image: return "选择并预览图片"
        case .location: return "读取当前位置"
        case .bluetooth: return "扫描附近蓝牙设备"
        case .clipboard: return "读取或写入剪贴板"
        case .http: return "发送请求"
        case .host: return "在 Drel 里打开"
        case .action: return "调用"
        }
    }

    /// The title of the device card for this shape.
    var cardTitle: String {
        switch self {
        case .video: return "选择视频"
        case .audio: return "麦克风"
        case .sensor: return "实时数据"
        case .capture: return "截图标注"
        case .image: return "选择图片"
        case .location: return "当前位置"
        case .bluetooth: return "附近蓝牙设备"
        case .clipboard: return "剪贴板"
        case .http: return "发送请求"
        case .host: return "在 Drel 里打开"
        case .action: return "设备体验"
        }
    }
}
