import Foundation

/// What has to be true before an interface can be tried. It is declared
/// once here and shown in three places with the same words: the yellow
/// "使用前须知" notice above the device card, the lab page, and the
/// published docs and skill index (both generated from this table by
/// `tools/build-drel-lab-preconditions.py`).
struct SDKLabPrecondition: Hashable {
    enum Kind: String, CaseIterable {
        /// An iOS permission prompt; `value` names the permission
        /// (microphone, location, bluetooth, camera).
        case systemPermission
        /// The simulator cannot do it.
        case realDevice
        case network
        /// The page or app must already be registered on this device.
        case registeredApp
        /// The notification only shows up when notifications are allowed.
        case notificationsEnabled
        /// The call has to come from a tap on the page.
        case userGesture
        /// Only a Drel build at or above `value` has it.
        case hostBuild
        case other
    }

    let kind: Kind
    let value: String?
    let title: String
    let detail: String

    static func systemPermission(_ permission: String, _ title: String, _ detail: String) -> SDKLabPrecondition {
        SDKLabPrecondition(kind: .systemPermission, value: permission, title: title, detail: detail)
    }

    static func realDevice(_ title: String, _ detail: String) -> SDKLabPrecondition {
        SDKLabPrecondition(kind: .realDevice, value: nil, title: title, detail: detail)
    }

    static func network(_ title: String, _ detail: String) -> SDKLabPrecondition {
        SDKLabPrecondition(kind: .network, value: nil, title: title, detail: detail)
    }

    static func registeredApp(_ title: String, _ detail: String) -> SDKLabPrecondition {
        SDKLabPrecondition(kind: .registeredApp, value: nil, title: title, detail: detail)
    }

    static func notificationsEnabled(_ title: String, _ detail: String) -> SDKLabPrecondition {
        SDKLabPrecondition(kind: .notificationsEnabled, value: nil, title: title, detail: detail)
    }

    static func userGesture(_ title: String, _ detail: String) -> SDKLabPrecondition {
        SDKLabPrecondition(kind: .userGesture, value: nil, title: title, detail: detail)
    }

    static func hostBuild(_ build: String, _ detail: String) -> SDKLabPrecondition {
        SDKLabPrecondition(kind: .hostBuild, value: build, title: "需要 Drel \(build) 及以上", detail: detail)
    }

    static func other(_ title: String, _ detail: String) -> SDKLabPrecondition {
        SDKLabPrecondition(kind: .other, value: nil, title: title, detail: detail)
    }

    /// The row the lab page renders from the `prepare` context.
    var jsonObject: [String: Any] {
        ["kind": kind.rawValue, "value": value ?? "", "title": title, "detail": detail]
    }
}

extension SDKLabInterface {
    /// Empty for an interface that can be tried as is.
    var preconditions: [SDKLabPrecondition] { SDKLabPreconditions.table[id] ?? [] }
}

/// One row per catalogue entry, most blocking first. Every row is a code
/// fact about the shipped host, not an impression; the pointers below name
/// the handler or gate that makes it true (WebBridgeKit paths are relative
/// to the framework repository at the revision in `framework-revision.txt`).
///
/// No iOS system permission is involved in `sensors` (`.motion`), `clipboard`
/// (`.clipboard`), `share` (`.share`), `addToHomeScreen` (`.homeScreen`),
/// `captureScreenshot` (`.fileExport`) or library picking (`.photoLibrary`):
/// `HTMLAppSystemPermissionAdapter.authorizationStatus(for:)` answers
/// `.granted` for them without asking iOS. Microphone, location, bluetooth
/// and the camera do prompt, and each is declared below.
enum SDKLabPreconditions {
    // lab-preconditions:start
    // Parsed by tools/build-drel-lab-preconditions.py. Keep rows to
    // `.kind("…")` literals and the named rows defined here.

    /// Every Manifest v2 action is refused without a recent tap on the page
    /// (`WebJavaScriptBridge.authorizeIfNeeded`, gesture gate).
    static let tapped = SDKLabPrecondition.userGesture(
        "需要用户点击",
        "必须由页面上的点击触发；页面加载后自动调用会被拒绝。")

    /// A Manifest v2 action is refused with「应用未在签名 Manifest 中声明此操作」
    /// unless the signed manifest declares it for the exact origin. The host
    /// vouches for the lab page, so the lab skips this.
    static let declared = SDKLabPrecondition.other(
        "网页应用需先声明",
        "在自己的网页应用里调用，要先在签名清单的 capabilities_v2 里声明这个动作和准确的 origin；体验室页面由 Drel 担保，可以跳过。")

    /// The four grant-based actions (`HTMLAppBridgeCapabilityPolicy.isGrantBasedAction`)
    /// also show Drel's consent panel before the first run; the lab page is
    /// host-owned and skips the panel.
    static let declaredWithConsent = SDKLabPrecondition.other(
        "网页应用需先声明并授权",
        "在自己的网页应用里调用，要先在签名清单的 capabilities_v2 里声明这个动作，首次调用会弹出 Drel 的授权面板；体验室页面由 Drel 担保，不弹面板。")

    /// Media actions are capability-backed (`HTMLAppBridgeCapabilityPolicy.mediaActions`):
    /// the manifest must list the capability and the user must have granted it.
    static let mediaDeclared = SDKLabPrecondition.other(
        "网页应用需先声明能力",
        "在自己的网页应用里调用，要在签名清单的 capabilities 里声明对应能力并经用户授权；体验室页面由 Drel 担保。")

    /// An endpoint needs the device's own push address and a phone that can
    /// receive APNs (`official-push.js` answers 404 "no paired recipient"
    /// for a key without a registered device token).
    static let pushPreconditions: [SDKLabPrecondition] = [
        .other(
            "本机已生成推送地址",
            "先在 Drel 首页生成「你的推送地址」；体验室会自动填入，日志里只显示掩码。"),
        .realDevice(
            "需要真机接收",
            "推送经 APNs 送达，模拟器收不到；设备还没完成推送注册时返回 404 no paired recipient。"),
        .notificationsEnabled(
            "要看到通知需开启通知权限",
            "返回 200 只表示服务端已发出；通知权限关闭时，通知中心里不会出现这条推送。"),
        .network("需要联网", "请求发往 api.drel.app。"),
    ]

    static let table: [String: [SDKLabPrecondition]] = [
        // `WebSensorsHandler.startGyroscope` guards `isGyroAvailable` and
        // rejects with "Gyroscope not available" (`Accelerometer not available`
        // for the accelerometer); the simulator has neither sensor.
        "sensors": [
            .realDevice(
                "需要真机",
                "模拟器没有陀螺仪和加速度计，调用会返回 Gyroscope not available 或 Accelerometer not available。"),
            Self.tapped,
            Self.declaredWithConsent,
        ],
        // `WebAudioLevelHandler.start` asks `AVAudioSession.requestRecordPermission`
        // and refuses outside the foreground; the background and interruption
        // observers stop a running stream. Opened by the host in 1.5.2 (138).
        "audioLevel": [
            .systemPermission(
                "microphone", "首次点击弹出麦克风授权",
                "点「允许」后开始采集；点「不允许」后要到系统设置里重新开启。"),
            .other(
                "仅在前台采集",
                "切到后台、锁屏或被来电打断时会自动停止，回到页面后需要重新开始。"),
            Self.tapped,
            Self.declaredWithConsent,
            .hostBuild(
                "1.5.2 (138)",
                "1.5.2 (138) 起的 TestFlight 和 1.5.4 起的 App Store 版本提供；更早的版本返回「未开放」。"),
        ],
        // `DrelBluetoothAction.allowlistIfEnabled` adds bluetooth to the host's
        // action allowlist in builds with `DREL_183_BLUETOOTH` (1.5.9 build
        // 183); earlier builds answer "Action is not enabled by the host
        // policy". `WebBluetoothHandler` creates a CBCentralManager, which is
        // what makes iOS ask, and the Simulator has no Bluetooth hardware (the
        // CI UI test reads `available: false` there).
        "bluetooth": [
            .hostBuild("1.5.9 (183)", "1.5.9 (183) 起提供；更早的版本返回「未开放」。"),
            .realDevice("需要真机", "模拟器没有蓝牙硬件，状态会返回 unsupported 或 unknown；扫描附近设备要用真机。"),
            .systemPermission(
                "bluetooth", "首次调用弹出蓝牙授权",
                "iOS 会询问是否允许使用蓝牙；拒绝后要到「设置 → 隐私与安全性 → 蓝牙」里重新允许。"),
        ],
        // `WebLocationHandler` shows its own allow/deny alert, then
        // `requestWhenInUseAuthorization()` raises the iOS prompt; it refuses
        // outright when system location services are off.
        "getLocation": [
            .systemPermission(
                "location", "首次点击弹出定位授权",
                "先点 Drel 的「允许」，iOS 再询问位置权限；拒绝后要到系统设置里重新开启。"),
            .other(
                "模拟器需先设定位置",
                "模拟器默认没有位置数据，要先在 Features ▸ Location 里选一个位置；真机首次定位可能要等几秒。"),
            Self.tapped,
            Self.declaredWithConsent,
        ],
        // `WebVibrateHandler` plays `kSystemSoundID_Vibrate` and
        // `WebHapticHandler` fires a UIFeedbackGenerator; neither checks for
        // hardware, so both answer success on a simulator that cannot be felt.
        "vibrate": [
            .realDevice("需要真机才能感觉到", "模拟器没有振动马达：调用会成功返回，但不会有振动。"),
            Self.tapped,
            Self.declared,
        ],
        "haptic": [
            .realDevice("需要真机才能感觉到", "模拟器没有 Taptic Engine：调用会成功返回，但不会有触感。"),
            Self.tapped,
            Self.declared,
        ],
        // `WebShareHandler.presentShare` presents a UIActivityViewController.
        "share": [
            Self.tapped,
            Self.declared,
        ],
        // `WebLayoutHandler.setFullscreen` posts BarkStatusBarVisibilityChanged;
        // only WebViewController and WebBrowserViewController observe it. In
        // the lab `SDKLabBridgeHost.onFullscreen` answers for the lab's own
        // page: the lab hides its navigation bar and status bar and keeps an
        // 退出全屏 button.
        "fullscreen": [
            .other(
                "只影响网页容器",
                "切换的是承载当前网页的 Drel 导航栏和状态栏，边缘保留返回控件；网页嵌在别的 App 里时没有效果。"),
            .other(
                "体验室里的演示路径",
                "体验室隐藏的是自己的导航栏和状态栏，并一直保留「退出全屏」；真实网页应用里的行为以示例应用为准。"),
            Self.tapped,
            Self.declared,
        ],
        // `WebClipboardHandler` reads and writes UIPasteboard.general.
        "clipboard": [
            Self.tapped,
            Self.declaredWithConsent,
        ],
        // `WebAddToHomeScreenHandler` needs a registered app that owns the
        // document (`homeScreenContext`), and `DrelHomeScreenScope.owner`
        // returns nil for a host-owned document such as the lab page. The
        // lab's card runs the host's own provider and presenter for a
        // registered app the user picks (`SDKLabAddToHomeScreenDemo`).
        "addToHomeScreen": [
            .registeredApp(
                "当前网页须属于已注册应用",
                "只能把当前网页所属、已在本机注册的应用加到 Drel 应用页。"),
            .other(
                "体验室里的演示路径",
                "体验室页面不属于任何应用：这里选一个已注册应用，以它的身份走宿主的添加流程；真实网页应用里的行为以示例应用为准。"),
            Self.tapped,
            Self.declared,
        ],
        // `WebCaptureHandler` snapshots the web view; allowlisted by the host
        // under `DREL_159_SCREEN_CAPTURE` (1.5.9).
        "captureScreenshot": [
            .hostBuild("1.5.9", "1.5.9 起提供；更早的版本返回「未开放」。"),
            .hostBuild("1.5.9 (186)", "编号说明（notes 参数、merged / original 字段）从这里起提供；更早的 1.5.9 只交回 url，忽略 notes。"),
            Self.mediaDeclared,
        ],
        // `WebMediaPickerHandler`: the library source is a PHPickerViewController
        // (no photo-library permission); the camera source checks
        // `isSourceTypeAvailable(.camera)` and asks `AVCaptureDevice.requestAccess`.
        // Allowlisted by the host under `DREL_158_MEDIA_PICK` (1.5.8).
        "pickImage": [
            .hostBuild("1.5.8", "1.5.8 起提供；更早的版本返回「未开放」。"),
            Self.mediaDeclared,
            .systemPermission(
                "camera", "拍照时需要相机权限",
                "source 为 library 时用系统相册选择器，不需要权限；source 为 camera 时首次会弹出相机授权。"),
            .realDevice(
                "拍照需要真机",
                "模拟器没有摄像头，source 为 camera 时返回不可用；相册选图在模拟器上可以体验。"),
        ],
        // `WebVideoPickerHandler` is a PHPickerViewController filtered to videos.
        "pickVideo": [
            .hostBuild("1.5.8", "1.5.8 起提供；更早的版本返回「未开放」。"),
            Self.mediaDeclared,
            .other("相册里要有视频", "从系统相册选择器里挑一条视频；相册是空的就先拍一条或导入一段。"),
        ],
        // `DrelWebPreviewBridge`: the source document must be the VOT origin and
        // the VOT app must be registered (`hasManagedTrust`); a tap on the
        // marked element authorizes one open for 10 seconds; `DrelWebPreviewPolicy`
        // `.grantURL` accepts only the per-asset `/__grant?t=…` address.
        "open-web-preview": [
            .hostBuild(
                "1.5.8 (172)",
                "1.5.8 起随 Drel 提供；更早的版本和普通浏览器里 getCapabilities 返回 unavailable。"),
            .registeredApp(
                "仅对 VOT 开放",
                "调用页必须来自 https://vot.19930810.xyz:8443，且本机已注册 VOT 应用；其他网页得到 unavailable。"),
            .userGesture(
                "需要点击带标记的按钮",
                "按钮要带 data-drel-web-preview 属性并由用户点击；一次点击只在 10 秒内授权一次打开。"),
            .network("需要联网", "预览页从网络加载，加载失败会关闭并返回 failed，可按文档降级到 iframe。"),
            .other(
                "URL 必须是一次性授权地址",
                "只接受 https://p-<32 位十六进制>.vot.19930810.xyz:8443/__grant?t=… 形式的地址，普通网址返回 blocked。"),
        ],
        // `window.DrelRuntime` is installed by the host on every container.
        "runtime": [],
        // Read-only: the bridge answers before any gate or prompt runs.
        "getCapabilities": [],
        "push": Self.pushPreconditions,
        "bark-push": Self.pushPreconditions,
        // The approval endpoints authenticate with the device key and refuse an
        // unknown key (401) or an unknown requestId (404).
        "approval-status": [
            .realDevice(
                "需要真机",
                "接口用 Bearer 设备密钥鉴权，密钥要对应已注册的推送设备；模拟器拿不到 APNs 令牌，会返回 401 Invalid device key。"),
            .other(
                "需要一条真实的审批请求",
                "requestId 要是服务端已有的审批；默认的 approval-42 只是示例，查询会返回 404。先发一条带 approval 的推送创建审批，再用它的 requestId。"),
            .network("需要联网", "请求发往 api.drel.app。"),
        ],
        "approval-response": [
            .realDevice(
                "需要真机",
                "接口用 Bearer 设备密钥鉴权，密钥要对应已注册的推送设备；模拟器拿不到 APNs 令牌，会返回 401 Invalid device key。"),
            .other(
                "需要一条真实的审批请求",
                "requestId 要是服务端已有的审批；默认的 approval-42 只是示例，提交会返回 404。先发一条带 approval 的推送创建审批，再用它的 requestId。"),
            .other(
                "只能响应等待中的审批",
                "审批要仍处于 pending，expectedRevision 要等于当前版本；重复提交或版本不符返回 409。"),
            .network("需要联网", "请求发往 api.drel.app。"),
        ],
        // `DrelExternalAppLinkOpener` opens only apps already trusted on the
        // device and never falls back to a browser; the route resolver rejects
        // a route the signed manifest does not list.
        "route": [
            .registeredApp(
                "本机需已注册该应用",
                "appId 必须是本机已注册并受信任的应用，route 要在它的签名清单里；未注册或路由不符时不会打开。"),
        ],
        "app-link": [
            .registeredApp(
                "本机需已注册该应用",
                "只打开本机已注册并受信任的应用；未注册的 app_id 会提示无法打开，不会转去浏览器。"),
            .hostBuild("1.4.0 (75)", "外部链接协议自 Drel 1.4.0 (75) 起支持。"),
        ],
        // `SDKLabHostContext.App` offers an app as offline only when its
        // manifest carries a resource manifest URL and digest; the package is
        // downloaded and verified before it can launch without the network.
        "offline": [
            .registeredApp(
                "应用需声明离线包",
                "所选应用要在签名清单里声明离线包（资源清单地址和摘要）；没有离线包的应用不会出现在可选项里。"),
            .network("首次需联网下载", "离线包要先联网下载并校验，之后才能从本地包启动。"),
            .realDevice(
                "断网验证需要真机",
                "模拟器和 Mac 共用网络；要验证断网启动，请在真机上开飞行模式。"),
        ],
    ]
    // lab-preconditions:end
}
