import XCTest

/// Guard: every interface the SDK Lab lists can be experienced.
///
/// The list is the running app's own catalogue — the rows of the lab's
/// directory — never a copy kept in this file. `expectations` names every
/// interface and says what the simulator answers for it. The test fails for
/// an interface the table does not know, for a table entry that names no
/// interface, and for any answer outside its expectation: a refused call
/// (`error`), `status: cancelled`, "not enabled by the host policy", a
/// denied permission, or a call that never answers.
///
/// Each interface gets an app launch of its own and is exercised from the
/// directory — detail, primary control, answer — so one entry cannot carry
/// state into the next.
///
/// Run it with the automation library's Default-level logging off, as the
/// CI job does:
/// `xcrun simctl spawn <udid> log config --mode level:off --subsystem com.apple.dt.xctest`.
/// Every UI query makes the app log a snapshot of its whole interface tree;
/// a process that logs too much is quarantined by libtrace, and a session
/// that walks 23 interfaces did not get through before this. The setting
/// outlives a simulator shutdown, so put it back afterwards:
/// `log config --reset --subsystem com.apple.dt.xctest`.
final class SDKLabExperienceTests: XCTestCase {
    private enum Outcome {
        /// The call answered `success: true` and the answer carries every
        /// fragment; `alternatives`, when given, is a list of fragment lists
        /// of which one must be present too. `transparent` skips the scan
        /// for failure words: a capability report legitimately contains
        /// words such as `denied` as data.
        case answers(
            _ fragments: [String], alternatives: [[String]]? = nil, transparent: Bool = false,
            // `captureScreenshot` answers with its fields at the top level and
            // no `success` key; the page reads that as success.
            success: Bool = true)
        /// A page global rather than a Bridge call: no `success` field, the
        /// answer carries every fragment.
        case reports(_ fragments: [String])
        /// A limit of this simulator: the handler refuses with this text.
        case refuses(_ text: String)
        /// The page reports the server's answer: `{ httpStatus, body }`.
        case http(status: Int, body: String)
        /// The user closed the panel the call opened; the call then answers
        /// `cancelled: true`, which is the correct answer to that action.
        case dismissed
        /// `drel://app` handed control to Drel and the app opened. Drel
        /// refusing it is a failure, with Drel's reason on the line.
        case appLink
        /// The host panel opened a lab example; there is no call to answer.
        case hostPage

        var isAppLink: Bool {
            if case .appLink = self { return true }
            return false
        }

        /// Judged by what appeared, not by an answer on the card.
        var needsNoAnswer: Bool {
            switch self {
            case .appLink, .hostPage: return true
            default: return false
            }
        }
    }

    private enum Trigger {
        case tap
        /// Hold the primary control (`press(forDuration:)`).
        case press(TimeInterval)
        /// A stream that starts on the first tap; an answer may come first.
        case stream
    }

    /// A surface the call opens before there is anything to read.
    private enum Surface {
        case none, shareSheet, photoPicker, annotationEditor, hostPage, fullscreen, immersiveApp
    }

    private struct Expectation {
        let trigger: Trigger
        let surface: Surface
        let outcome: Outcome
        /// What the simulator answered when the table was written.
        let evidence: String
    }

    private static let unpaired = "模拟器拿不到 APNs 令牌，本机推送标识未在服务端注册"

    /// The expected result of every catalogue entry on the simulator. Every
    /// line is backed by an answer observed in this lab on the simulator.
    private static let expectations: [String: Expectation] = [
        "sensors": .init(
            trigger: .stream, surface: .none, outcome: .refuses("Gyroscope not available"),
            evidence: "模拟器没有陀螺仪，宿主如实拒绝：{\"error\":\"Gyroscope not available\"}"),
        "audioLevel": .init(
            trigger: .press(1.2), surface: .none,
            outcome: .answers(["Monitoring stopped"]),
            evidence: "按住 1.2 秒松开返回 {\"message\":\"Monitoring stopped\"}；页面「点击开始」返回 {\"message\":\"Monitoring started\",\"fps\":30}；首次使用先弹麦克风授权"),
        "bluetooth": .init(
            trigger: .tap, surface: .none,
            outcome: .answers(["\"available\":false"], alternatives: [["\"state\":\"unsupported\""], ["\"state\":\"unknown\""]]),
            evidence: "CoreBluetooth 在模拟器不可用：{\"available\":false,\"state\":\"unknown\"}"),
        "getLocation": .init(
            trigger: .tap, surface: .none,
            outcome: .answers(["\"latitude\":", "\"longitude\":", "\"accuracy\":"]),
            evidence: "允许系统定位后返回坐标（模拟器位置 31.2304,121.4737）"),
        "vibrate": .init(
            trigger: .tap, surface: .none, outcome: .answers(["\"duration\":"]),
            evidence: "调用成功 {\"duration\":1000}；模拟器没有振动体感"),
        "haptic": .init(
            trigger: .tap, surface: .none, outcome: .answers(["\"style\":"]),
            evidence: "调用成功 {\"style\":\"medium\"}；模拟器没有触感"),
        "share": .init(
            trigger: .tap, surface: .shareSheet, outcome: .answers([]),
            evidence: "系统分享面板弹出，调用随即返回 success:true"),
        "fullscreen": .init(
            trigger: .tap, surface: .fullscreen, outcome: .answers(["\"fullscreen\":true"]),
            evidence: "返回 {\"fullscreen\":true}，体验室隐藏自己的导航栏和状态栏，「退出全屏」一键恢复"),
        "clipboard": .init(
            trigger: .tap, surface: .none, outcome: .answers(["\"text\":"]),
            evidence: "读取返回 data.text（剪贴板为空时是空串）"),
        "addToHomeScreen": .init(
            trigger: .tap, surface: .none,
            outcome: .answers([], alternatives: [["\"result\":\"added\""], ["\"result\":\"alreadyPresent\""]]),
            evidence: "以所选已注册应用的身份走宿主添加流程，返回 result: added 或 alreadyPresent"),
        "captureScreenshot": .init(
            trigger: .tap, surface: .annotationEditor,
            outcome: .answers(["\"url\":", "\"width\":", "\"height\":", "\"format\":\"webp\""], success: false),
            evidence: "截图并标注 → 编辑器 → 发送，字段在顶层（没有 success 键）：url / width / height / format / lossless"),
        "pickImage": .init(
            trigger: .tap, surface: .photoPicker, outcome: .dismissed,
            evidence: "系统照片选择面板出现；取消后返回 cancelled:true"),
        "pickVideo": .init(
            trigger: .tap, surface: .photoPicker, outcome: .dismissed,
            evidence: "系统视频选择面板出现；取消后返回 cancelled:true"),
        "open-web-preview": .init(
            trigger: .tap, surface: .hostPage, outcome: .hostPage,
            evidence: "宿主面板以半屏打开体验室示例页，可关闭"),
        "runtime": .init(
            trigger: .tap, surface: .none,
            outcome: .reports(["\"appVersion\":", "\"buildNumber\":", "\"bridgeVersion\":"]),
            evidence: "页面读取 window.DrelRuntime，返回 appVersion / buildNumber / bridgeVersion / isOfflinePackage"),
        "getCapabilities": .init(
            trigger: .tap, surface: .none,
            outcome: .answers(["\"schemaVersion\":", "\"actions\":"], transparent: true),
            evidence: "返回 success:true 与全部动作的能力快照"),
        "push": .init(
            trigger: .tap, surface: .none, outcome: .http(status: 404, body: "no paired recipient"),
            evidence: "\(unpaired)：HTTP 404 {\"error\":\"no paired recipient\"}；已配对的真机是成功体"),
        "bark-push": .init(
            trigger: .tap, surface: .none, outcome: .http(status: 404, body: "no paired recipient"),
            evidence: "\(unpaired)：HTTP 404 {\"error\":\"no paired recipient\"}；已配对的真机是成功体"),
        "approval-status": .init(
            trigger: .tap, surface: .none, outcome: .http(status: 401, body: "Invalid device key"),
            evidence: "\(unpaired)：HTTP 401 {\"error\":\"Invalid device key\"}"),
        "approval-response": .init(
            trigger: .tap, surface: .none, outcome: .http(status: 401, body: "Invalid device key"),
            evidence: "\(unpaired)：HTTP 401 {\"error\":\"Invalid device key\"}"),
        "route": .init(
            trigger: .tap, surface: .immersiveApp, outcome: .appLink,
            evidence: "drel://app 拉起已注册的应用（dev.drel.action-demo），进入沉浸式容器"),
        "app-link": .init(
            trigger: .tap, surface: .immersiveApp, outcome: .appLink,
            evidence: "drel://app 拉起已注册的应用，进入沉浸式容器"),
        "offline": .init(
            trigger: .tap, surface: .immersiveApp, outcome: .appLink,
            evidence: "drel://app?app_id=… 不带 route，拉起带离线包的应用（dev.gyro.offline），进入沉浸式容器"),
    ]

    private struct State {
        var status = "nil"
        var request = "nil"
        var response = SDKLabExperienceTests.pending
    }

    private struct Line {
        let id: String
        var verdict = "通过"
        var note = ""
        var status = ""
        var response = ""
        var passed: Bool { !verdict.hasPrefix("失败") }
        var summary: String {
            "\(id) | \(verdict)\(note.isEmpty ? "" : "（\(note)）") | \(status) | \(response.prefix(200))"
        }
    }

    private static let returned = "Drel 已返回"
    private static let failed = "调用失败"
    private static let pending = "等待调用"
    private static let forbidden = ["error", "cancelled", "not enabled", "未开放", "rejected", "denied", "unauthorized"]

    private var app: XCUIApplication!
    private var springboard: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = [
            "--ui-testing",
            "--show-pwa-app-center",
            "--clear-last-session",
            "--reset-default-startup-app",
            "-AppleLanguages", "(zh-Hans)",
            "-AppleLocale", "zh_CN"
        ]
        var environment = ["AppleLanguages": "(zh-Hans)", "AppleLocale": "zh_CN"]
        app.launchEnvironment = environment
        addUIInterruptionMonitor(withDescription: "Paste Permission") { alert in
            for label in ["允许粘贴", "Allow Paste"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
        springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    }

    func testEveryCatalogueInterfaceCanBeExperienced() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("期望表描述的是模拟器的返回；真机请按表逐项手动验收")
        #else
        // One launch reads the catalogue; every interface then gets a launch
        // of its own (see `experience`).
        app.launch()
        XCTAssertTrue(enterLab(), "the lab entry did not open the directory")
        let catalogue = catalogueIDs()
        XCTAssertFalse(catalogue.isEmpty, "the directory lists no interface")
        let unknown = catalogue.filter { Self.expectations[$0] == nil }
        let stale = Self.expectations.keys.filter { !catalogue.contains($0) }.sorted()
        XCTAssertTrue(unknown.isEmpty, "these interfaces have no expectation yet: \(unknown)")
        XCTAssertTrue(stale.isEmpty, "these expectations name no interface: \(stale)")
        app.terminate()

        // A targeted rerun: `TEST_RUNNER_SDK_LAB_ONLY=push,bark-push xcodebuild test …`
        var ids = catalogue
        if let only = ProcessInfo.processInfo.environment["SDK_LAB_ONLY"], !only.isEmpty {
            ids = only.split(separator: ",").map(String.init).filter { catalogue.contains($0) }
            print("SDK-LAB-ONLY \(ids.joined(separator: " "))")
        }

        var lines: [Line] = []
        for id in ids where Self.expectations[id] != nil {
            // Printed at once: a run that is cut short still shows every
            // interface it got through.
            //
            // Every interface already starts from a launch of its own, so one
            // that fails is tried once more from a fresh launch. The demo page
            // is the live drel.app site, and a hosted runner sometimes takes
            // longer than any fixed wait to fetch it; an interface that really
            // fails fails the second launch too. Both answers go on the line.
            var line = experience(id)
            if !line.passed {
                let first = line.summary
                line = experience(id)
                if !line.passed { line.note = "两次都失败，首次：\(first)" }
            }
            lines.append(line)
            print("SDK-LAB-ROW \(line.summary)")
        }

        print("SDK-LAB-EXPERIENCE-TABLE \(lines.count) 项，通过 \(lines.filter(\.passed).count)，失败 \(lines.filter { !$0.passed }.count)")
        let table = XCTAttachment(string: lines.map(\.summary).joined(separator: "\n"))
        table.name = "sdk-lab-experience-table"
        table.lifetime = .keepAlways
        add(table)
        XCTAssertEqual(lines.filter { !$0.passed }.map(\.summary), [], "every catalogue interface must be experiencable")
        #endif
    }

    // MARK: - One interface, one launch

    /// Every UI query makes the app log a snapshot of its whole interface
    /// tree, and iOS quarantines — then kills, through the automation
    /// support library — a process that logs too much. One session cannot
    /// carry 23 interfaces, and it would let one entry's state leak into the
    /// next anyway. So each interface starts from the directory of a fresh
    /// launch and the app is terminated when its answer is recorded.
    private func experience(_ id: String) -> Line {
        let expectation = Self.expectations[id]!
        var line = Line(id: id)
        app.launch()
        guard enterLab(), open(id) else {
            line.verdict = "失败：进不了体验室或打不开详情页"
            shoot("\(id)-not-open")
            app.terminate()
            return line
        }
        guard let control = primaryControl() else {
            line.verdict = "失败：详情页没有加载出主按钮"
            shoot("\(id)-no-control")
            app.terminate()
            return line
        }
        guard bringIntoView(control) else {
            line.verdict = "失败：主按钮没能滚进可点区域（\(control.frame)）"
            shoot("\(id)-out-of-reach")
            app.terminate()
            return line
        }
        var state = State()
        switch expectation.surface {
        case .none:
            state = fire(expectation.trigger, on: control, line: &line)
        case .shareSheet:
            control.tap()
            state = settle(12)
            closeShareSheet(&line)
        case .photoPicker:
            control.tap()
            openAndClosePicker(&line)
            state = settle(12)
        case .annotationEditor:
            control.tap()
            sendFromEditor(&line)
            state = settle(20)
        case .hostPage:
            control.tap()
            openAndCloseHostPage(&line)
        case .fullscreen:
            control.tap()
            state = settle(10)
            checkFullscreen(&line)
        case .immersiveApp:
            // The page keeps its button disabled until Drel hands it the
            // registered apps, and that list only arrives with the gateway
            // bootstrap (network). A disabled button is in the accessibility
            // tree like an enabled one, so "exists" says nothing: wait for
            // enabled, and name the page's own reason when it never is.
            guard waitEnabled(control, seconds: 150, line: &line) else {
                app.terminate()
                return line
            }
            tapUntilHandedOver(&line)
            checkAppLink(&line)
        }
        if line.passed, let problem = judge(expectation, state) {
            line.verdict = "失败：\(problem)"
        }
        line.status = state.status
        line.response = state.response
        attach(id, state)
        shoot(id)
        app.terminate()
        return line
    }

    private func fire(_ trigger: Trigger, on control: XCUIElement, line: inout Line) -> State {
        switch trigger {
        case .tap:
            control.tap()
            return settle(20)
        case .press(let seconds):
            control.press(forDuration: seconds)
            _ = settle(14)
            // The first hold can be cut short by the microphone prompt; the
            // second one runs with the permission granted.
            if allowSystemPrompts() {
                line.note += "首次按住被麦克风授权打断，已重按"
                RunLoop.current.run(until: Date().addingTimeInterval(1))
                control.press(forDuration: seconds)
            }
            let state = settle(14)
            proveStreamStarts(&line)
            return state
        case .stream:
            let state = settle(2.5)
            if state.response == Self.pending {
                control.tap()
                return settle(20)
            }
            return state
        }
    }

    /// A hold only shows its last answer (the release). The page's own
    /// toggle starts and stops without a hold, which proves the stream
    /// really starts and then stops.
    private func proveStreamStarts(_ line: inout Line) {
        let start = app.webViews.buttons["点击开始"].firstMatch
        guard start.waitForExistence(timeout: 3), bringIntoView(start) else {
            line.verdict = "失败：按住录音后页面没有「点击开始」"
            return
        }
        start.tap()
        let started = settle(14)
        allowSystemPrompts()
        if !started.response.contains("Monitoring started") {
            line.verdict = "失败：开始采集没有返回 Monitoring started，实际：\(started.response.prefix(200))"
        }
        let stop = app.webViews.buttons["点击停止"].firstMatch
        if stop.waitForExistence(timeout: 3) {
            if bringIntoView(stop) {
                stop.tap()
                let stopped = settle(14)
                if !stopped.response.contains("Monitoring stopped") {
                    line.verdict = "失败：停止采集没有返回 Monitoring stopped，实际：\(stopped.response.prefix(200))"
                }
            } else {
                line.verdict = "失败：「点击停止」没能滚进可点区域（\(stop.frame)）"
            }
        }
        line.note += "按住返回见出参；「点击开始 / 点击停止」另证 Monitoring started / stopped"
    }

    private func closeShareSheet(_ line: inout Line) {
        let closeButtons = [app.buttons["关闭"].firstMatch, app.buttons["Close"].firstMatch]
        // iOS 27's Liquid Glass UIActivityViewController removed the top-right
        // Close ("关闭") button; detect the sheet via its ActivityListView or
        // Copy action as well, then dismiss by tapping close or the backdrop.
        let sheetIndicators: [XCUIElement] = closeButtons + [
            app.otherElements["ActivityListView"].firstMatch,
            app.buttons["拷贝"].firstMatch,
            app.cells["拷贝"].firstMatch,
            app.buttons["Copy"].firstMatch,
            app.cells["Copy"].firstMatch
        ]
        let deadline = Date().addingTimeInterval(8)
        var appeared = false
        while Date() < deadline {
            if sheetIndicators.contains(where: \.exists) {
                appeared = true
                break
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        guard appeared else {
            line.verdict = "失败：系统分享面板没有出现"
            return
        }
        shoot("\(line.id)-panel")
        if let close = closeButtons.first(where: { $0.exists && $0.isHittable }) {
            close.tap()
        } else {
            // Tap above the half-height share sheet to dismiss it on iOS 27.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.18)).tap()
        }
        line.note = "系统分享面板已出现并关闭"
    }

    private func openAndClosePicker(_ line: inout Line) {
        let cancel = app.buttons["取消"].firstMatch
        guard cancel.waitForExistence(timeout: 15) else {
            line.verdict = "失败：系统选择面板没有出现"
            return
        }
        shoot("\(line.id)-panel")
        cancel.tap()
        line.note = "系统选择面板已出现并取消"
    }

    private func sendFromEditor(_ line: inout Line) {
        let send = app.buttons["annotation.send"]
        guard send.waitForExistence(timeout: 20) else {
            line.verdict = "失败：截图后没有进入标注编辑器"
            return
        }
        shoot("\(line.id)-panel")
        send.tap()
        line.note = "标注编辑器已出现，已发送"
    }

    private func openAndCloseHostPage(_ line: inout Line) {
        let close = app.buttons["DrelHostPage.close"]
        guard close.waitForExistence(timeout: 12) else {
            line.verdict = "失败：宿主面板没有出现"
            return
        }
        shoot("\(line.id)-panel")
        close.tap()
        line.note = "宿主面板已打开并关闭"
    }

    /// `fullscreen` is about the host chrome: the lab's own navigation bar
    /// and the status bar go away, and the always-visible 退出全屏 brings
    /// them back.
    private func checkFullscreen(_ line: inout Line) {
        let back = app.buttons["返回"].firstMatch
        let hidden = XCTWaiter().wait(
            for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: back)], timeout: 5
        ) == .completed
        shoot("\(line.id)-fullscreen")
        let exit = app.buttons["sdkLab.fullscreen.exit"]
        guard exit.waitForExistence(timeout: 3) else {
            line.verdict = "失败：全屏后没有「退出全屏」"
            return
        }
        exit.tap()
        let restored = back.waitForExistence(timeout: 5)
        line.note = "导航栏\(hidden ? "已隐藏" : "仍在")，退出后\(restored ? "已恢复" : "没有恢复")"
        if !hidden { line.verdict = "失败：调用成功但页面没有进入全屏（导航栏仍在）" }
        if !restored { line.verdict = "失败：退出全屏后导航栏没有恢复" }
    }

    /// The page hands `drel://app` to Drel and never gets an answer itself:
    /// the proof is that Drel opened the app. Drel saying why it could not
    /// goes on the line and fails the entry.
    /// Whether a web button became enabled in time. A disabled one is left
    /// described on the line: its label is the page's own explanation.
    private func waitEnabled(_ element: XCUIElement, seconds: TimeInterval, line: inout Line) -> Bool {
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: element)
        let result = XCTWaiter().wait(for: [enabled], timeout: seconds)
        if result == .completed { return true }
        line.verdict = "失败：页面的按钮是禁用的「\(element.label)」（Drel 还没从网关拿到应用清单）"
        shoot("\(line.id)-disabled")
        return false
    }

    /// Taps the page's open button until Drel reacts.
    ///
    /// The simulator's log of a hosted run shows the page never handing the
    /// `drel://` link over on the first tap: the app picker above the button
    /// is focused (its options are on screen), and the tap only closes it.
    /// So after a tap that changed nothing, the picker is dismissed by a tap
    /// on the page's own title area and the button is tapped again.
    private func tapUntilHandedOver(_ line: inout Line, attempts: Int = 3) {
        for attempt in 1...max(attempts, 1) {
            guard let control = primaryControlQuick() else { break }
            bringIntoView(control)
            control.tap()
            if appLinkAnswered(within: 8) { return }
            line.note += "第 \(attempt) 次点击后 Drel 没有反应；"
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
    }

    /// The open button, without the loading budget (the page is up by now).
    private func primaryControlQuick() -> XCUIElement? {
        let native = app.buttons["sdkLab.call"]
        if native.exists { return native }
        let page = app.webViews.buttons.firstMatch
        return page.exists ? openButton(inPage: page) : nil
    }

    /// Whether Drel (or iOS) showed any answer to a `drel://` handover.
    private func appLinkAnswered(within timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if appLinkAnswerOnScreen() != nil { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        return false
    }

    private func appLinkAnswerOnScreen() -> XCUIElement? {
        let capsule = app.descendants(matching: .any)["browserManager.immersiveReturnButton"].firstMatch
        if capsule.exists { return capsule }
        let sheet = app.sheets.firstMatch
        if sheet.exists { return sheet }
        let alert = app.alerts.firstMatch
        if alert.exists { return alert }
        let systemAlert = springboard.alerts.firstMatch
        if systemAlert.exists { return systemAlert }
        return nil
    }

    private func checkAppLink(_ line: inout Line) {
        let capsule = app.descendants(matching: .any)["browserManager.immersiveReturnButton"].firstMatch
        // A refusal is an action sheet (「无法打开…」) with the reason on it,
        // or an alert — Drel's own, or one iOS puts on the home screen.
        let sheet = app.sheets.firstMatch
        let alert = app.alerts.firstMatch
        let systemAlert = springboard.alerts.firstMatch
        // Opening the immersive container is slow on a loaded hosted runner:
        // poll for a while, and answer as soon as the capsule is there.
        let deadline = Date().addingTimeInterval(45)
        while Date() < deadline, !capsule.exists, !sheet.exists, !alert.exists, !systemAlert.exists {
            RunLoop.current.run(until: Date().addingTimeInterval(0.7))
        }
        if systemAlert.exists, !capsule.exists, !sheet.exists, !alert.exists {
            shoot("\(line.id)-system-alert")
            line.verdict = "失败：iOS 弹了系统提示「\(systemAlert.label.prefix(160))」"
            return
        }
        if capsule.exists {
            shoot("\(line.id)-opened")
            line.note = "Drel 已打开应用（沉浸式容器）"
        } else if sheet.exists || alert.exists {
            let reason = sheet.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ")
            shoot("\(line.id)-refused")
            line.verdict = "失败：Drel 无法打开应用：「\(sheet.exists ? reason.prefix(160) : alert.label.prefix(160))」"
            let dismiss = sheet.exists ? sheet.buttons["取消"].firstMatch : alert.buttons["好"].firstMatch
            if dismiss.exists { dismiss.tap() }
        } else {
            shoot("\(line.id)-nothing")
            line.verdict = "失败：Drel 没有打开应用，也没有说明原因"
            // The job log keeps only what reaches the assertion (xcpretty
            // drops the runner's stdout), so the screen goes on the line.
            line.note = "界面：\(outlineOfScreen())"
        }
    }

    /// What the app is showing, compressed: windows and anything that looks
    /// like a control, a sheet or a page, cut to fit an assertion message.
    private func outlineOfScreen() -> String {
        let lines = app.debugDescription
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("Attributes:") && !$0.hasPrefix("Element subtree") }
            .filter { $0.contains("Window") || $0.contains("Alert") || $0.contains("Sheet") || $0.contains("WebView")
                || $0.contains("NavigationBar") || $0.contains("Button") }
        let text = lines.prefix(28).joined(separator: " / ")
        return text.isEmpty ? "（空）" : String(text.prefix(1400))
    }

    /// The verdict for one answer, or nil when it is what the table expects.
    private func judge(_ expectation: Expectation, _ state: State) -> String? {
        // An app link is judged by what Drel did (`checkAppLink`), not by an
        // answer: the page hands `drel://app` over and hears nothing back.
        if expectation.outcome.isAppLink { return nil }
        // An app alert (`系统权限已关闭`…) means the call did not go through.
        let appAlert = app.alerts.firstMatch
        if appAlert.exists { return "App 弹了提示「\(appAlert.label)」" }
        let response = state.response
        if response == Self.pending, !expectation.outcome.needsNoAnswer {
            return "主按钮点下去没有应答（出参仍是「等待调用」）"
        }
        func missing(_ fragments: [String], in text: String) -> String? {
            let absent = fragments.filter { !text.contains($0) }
            return absent.isEmpty ? nil : "出参缺少 \(absent)，实际：\(response.prefix(200))"
        }
        func forbiddenHit(in text: String) -> String? {
            let lowered = text.lowercased()
            guard let word = Self.forbidden.first(where: { lowered.contains($0) }) else { return nil }
            return "出参含「\(word)」：\(response.prefix(200))"
        }
        func wrongStatus() -> String? {
            state.status == Self.returned ? nil : "状态是「\(state.status)」，不是「\(Self.returned)」"
        }
        switch expectation.outcome {
        case .answers(let fragments, let alternatives, let transparent, let success):
            if let problem = wrongStatus() { return problem }
            if !transparent, let hit = forbiddenHit(in: response) { return hit }
            let wanted = (success ? ["\"success\":true"] : []) + fragments
            if let problem = missing(wanted, in: response) { return problem }
            if let alternatives, !alternatives.contains(where: { option in option.allSatisfy { response.contains($0) } }) {
                return "出参不是 \(alternatives) 之一，实际：\(response.prefix(200))"
            }
            return nil
        case .reports(let fragments):
            if let problem = wrongStatus() { return problem }
            if let hit = forbiddenHit(in: response) { return hit }
            return missing(fragments, in: response)
        case .refuses(let text):
            guard state.status == Self.failed else { return "状态是「\(state.status)」，不是「\(Self.failed)」" }
            return response.contains(text) ? nil : "出参没有「\(text)」：\(response.prefix(200))"
        case .http(let status, let body):
            if let problem = wrongStatus() { return problem }
            return missing(["\"httpStatus\":\(status)", body], in: response)
        case .dismissed:
            if let problem = wrongStatus() { return problem }
            return missing(["\"cancelled\":true"], in: response)
        case .appLink, .hostPage:
            return nil
        }
    }

    // MARK: - Reading the card

    private var directory: XCUIElement { app.collectionViews["sdkLab.directory"] }

    private func read() -> State {
        let status = app.staticTexts["sdkLab.deviceStatus"]
        let request = app.staticTexts["sdkLab.request"].firstMatch
        let response = app.staticTexts["sdkLab.response"].firstMatch
        return State(
            status: status.exists ? status.label : "nil",
            request: request.exists ? request.label : "nil",
            response: response.exists ? response.label : Self.pending
        )
    }

    /// Waits until the answer is no longer「等待调用」, answering a system
    /// permission prompt on the way.
    private func settle(_ timeout: TimeInterval) -> State {
        let answered = app.staticTexts.matching(
            NSPredicate(format: "identifier == %@ AND label != %@", "sdkLab.response", Self.pending)
        ).firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, !answered.exists {
            allowHostAlert()
            allowSystemPrompts()
            RunLoop.current.run(until: Date().addingTimeInterval(0.7))
        }
        return read()
    }

    /// The notice above a device card pushes its control down the page. A tap
    /// on a control that sits under the navigation bar or in the home
    /// indicator's stretch of the screen goes nowhere — `isHittable` still
    /// says yes there — so the control is dragged, a little at a time, until
    /// its centre is clear of both, then it is tapped.
    ///
    /// Two things a plain swipe gets wrong. It moves the page by more than a
    /// screen, and the control it was meant to clear the bar ended up under
    /// it (offline, 2026-12-06). And a drag that starts inside the page's own
    /// web view is that page's gesture: the detail's scroll view never moves
    /// (approval-status, 2026-12-06: ten drags, the button stayed put). So
    /// each drag is a third of a screen, the finger holds still before it
    /// lifts, a frame only counts once it has stopped moving, and the drag
    /// starts on a stretch of the screen no web view covers.
    ///
    /// Every drag starts in the scroll view's own left gutter (x = 8): cards
    /// begin at 16, their fields and web views at 32. A centre drag lands on
    /// whatever the page puts there — a web view's own gesture
    /// (approval-status, 2026-12-06) or a text field's selection loupe
    /// (open-web-preview, 2026-12-07: its three parameters put text fields
    /// under every candidate stretch, the page never moved, and the control
    /// stayed at y = 821 under the home indicator).
    ///
    /// Returns false when the control could not be brought into reach.
    private func bringIntoView(_ element: XCUIElement) -> Bool {
        let screen = app.windows.firstMatch.frame
        let highest = screen.minY + 110
        let lowest = screen.maxY - 50
        var previous = CGRect.null
        for _ in 0..<10 {
            guard element.exists else { return false }
            let frame = settledFrame(element)
            guard frame != .null else { return false }
            if frame.width > 0, frame.height > 0, frame.midY >= highest, frame.midY <= lowest, element.isHittable { return true }
            // A page that is scrolled as far as it goes does not move again.
            if frame == previous { break }
            previous = frame
            let tooLow = frame.midY > lowest
            let covered = app.webViews.allElementsBoundByIndex.map(\.frame)
            let shares: [CGFloat] = tooLow ? [0.8, 0.7, 0.6, 0.9] : [0.2, 0.3, 0.4, 0.12]
            let height = screen.height
            let start = shares
                .map { screen.minY + $0 * height }
                .first { y in !covered.contains { $0.minY - 8 <= y && y <= $0.maxY + 8 } }
                ?? screen.minY + shares[0] * height
            let startX = screen.minX + 8
            let travel = height * 0.3 * (tooLow ? -1 : 1)
            let origin = app.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: startX, dy: start - screen.minY))
                .press(forDuration: 0.1, thenDragTo: origin.withOffset(CGVector(dx: startX, dy: start - screen.minY + travel)), withVelocity: .slow, thenHoldForDuration: 0.4)
        }
        // Nothing moved: a control that is on screen and clear of the bar is
        // still tapped; the caller's verdict says if that went nowhere.
        guard element.exists else { return false }
        let frame = element.frame
        // Check screen bounds BEFORE asking `isHittable`: on iOS 27 an off-screen
        // WKWebView button throws "Activation point invalid" inside `isHittable`
        // instead of returning false.
        guard frame.width > 0, frame.height > 0,
              frame.midY >= screen.minY + 100, frame.midY <= screen.maxY - 30 else { return false }
        return element.isHittable
    }

    /// The control's frame once it has stopped moving — while the page is
    /// still rendering or still coasting after a drag — or `.null` when the
    /// control is gone.
    private func settledFrame(_ element: XCUIElement) -> CGRect {
        var previous = CGRect.null
        for _ in 0..<12 {
            guard element.exists else { return .null }
            let frame = element.frame
            if frame == previous { return frame }
            previous = frame
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        }
        return previous
    }

    private func primaryControl() -> XCUIElement? {
        // A host card carries a native button under the page container's
        // identifier; a page shape only has the page's own button.
        let native = app.buttons["sdkLab.call"]
        if native.exists { return native }
        // The demo page is the live https://drel.app/lab/v1/ site. A hosted
        // runner outside the region can take well over a minute to fetch it,
        // so allow the same budget as the other online-page waits.
        let page = app.webViews.buttons.firstMatch
        return page.waitForExistence(timeout: 120) ? openButton(inPage: page) : nil
    }

    /// The page's open button, not the first button on the page.
    ///
    /// The host-shaped pages (route / app-link / offline) draw an app picker
    /// — a `<select>` — above their open button. In the accessibility tree the
    /// picker is a Button too and comes first, so `firstMatch` is the picker:
    /// every tap opened the app list and 「在 Drel 里打开」 was never tapped
    /// (the hosted lab job's screen outline and the absence of any link
    /// handover in the simulator log, 2026-12-15). Take the button whose label
    /// says it opens; a page with one button keeps it.
    private func openButton(inPage page: XCUIElement) -> XCUIElement {
        let opener = app.webViews.buttons.matching(NSPredicate(format: "label CONTAINS '打开'")).firstMatch
        return opener.exists ? opener : page
    }

    // MARK: - Navigation

    private func enterLab() -> Bool {
        let entry = app.descendants(matching: .any)["pwaHome.sdkLab"].firstMatch
        guard entry.waitForExistence(timeout: 20) else { return false }
        entry.tap()
        return directory.waitForExistence(timeout: 10)
    }

    private func row(_ id: String) -> XCUIElement { app.buttons["sdkLab.interface.\(id)"] }

    /// Every interface the directory lists, in its own order (read once).
    private func catalogueIDs() -> [String] {
        let prefix = "sdkLab.interface."
        var ids: [String] = []
        var previous = "none"
        for _ in 0..<40 {
            let visible = directory.buttons.allElementsBoundByIndex.map(\.identifier).filter { $0.hasPrefix(prefix) }
            for identifier in visible {
                let id = String(identifier.dropFirst(prefix.count))
                if !ids.contains(id) { ids.append(id) }
            }
            let signature = visible.joined(separator: ",")
            if signature == previous { break }
            previous = signature
            directory.swipeUp()
        }
        return ids
    }

    /// The search box narrows the directory to the one row wherever it sits,
    /// which keeps the number of UI queries — and so the app's log volume —
    /// the same for the first and the last entry.
    private func open(_ id: String) -> Bool {
        let search = app.textFields["sdkLab.search"]
        guard search.waitForExistence(timeout: 10) else { return false }
        search.tap()
        search.typeText(id)
        let target = row(id)
        guard target.waitForExistence(timeout: 5) else { return false }
        // On iOS 27 an off-screen or not-yet-laid-out element makes
        // `isHittable` throw "Activation point invalid" instead of answering
        // false, so judge the frame first.
        let frame = target.frame
        guard frame.width > 0, frame.height > 0, target.isHittable else { return false }
        target.tap()
        return app.scrollViews["sdkLab.interface"].waitForExistence(timeout: 10)
    }

    /// `WebLocationHandler` asks in its own alert (位置权限) before iOS does.
    /// Only an offer to allow is taken; an alert without one (`系统权限已关闭`)
    /// stays for the verdict to report.
    @discardableResult
    private func allowHostAlert() -> Bool {
        let alert = app.alerts.firstMatch
        guard alert.exists else { return false }
        for label in ["始终允许", "允许一次", "允许", "Allow"] where alert.buttons[label].exists {
            print("SDK-LAB-PROMPT 「\(alert.label)」→「\(label)」")
            alert.buttons[label].tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
            return true
        }
        return false
    }

    /// Answers a system permission prompt with the allow-type button.
    @discardableResult
    private func allowSystemPrompts() -> Bool {
        let alert = springboard.alerts.firstMatch
        guard alert.exists else { return false }
        // Read the title first: tapping a button dismisses the alert.
        let title = alert.label
        for label in ["使用App时允许", "使用App期间允许", "允许一次", "仅此一次", "允许", "Allow While Using App", "Allow Once", "Allow", "好", "OK"] {
            if springboard.buttons[label].exists {
                springboard.buttons[label].tap()
                print("SDK-LAB-PROMPT 「\(title)」→「\(label)」")
                RunLoop.current.run(until: Date().addingTimeInterval(1))
                return true
            }
        }
        return false
    }

    // MARK: - Evidence

    private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func attach(_ id: String, _ state: State) {
        let text = XCTAttachment(string: "入参：\(state.request)\n出参：\(state.response)\n状态：\(state.status)\n")
        text.name = "\(id)-answer"
        text.lifetime = .keepAlways
        add(text)
    }
}
