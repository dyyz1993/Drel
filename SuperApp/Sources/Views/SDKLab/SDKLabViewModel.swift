import Combine
import Foundation
import UIKit
import WebBridgeKit

@MainActor
final class SDKLabViewModel: ObservableObject {
    static let feedbackLimitBytes = 64 * 1024

    let version = SDKLabVersion.current
    let store = SDKLabLogStore()
    let host = SDKLabBridgeHost()

    @Published private(set) var interfaces: [SDKLabInterface] = SDKLabCatalog.interfaces()
    @Published private(set) var logs: [SDKLabLogEntry] = []
    @Published var selected: SDKLabInterface?
    @Published var parametersJSON: String = "{}"
    @Published private(set) var remoteSkills: [SDKLabRemoteSkill] = []
    @Published var remoteStatus: String = ""
    @Published var feedbackStatus: String = ""
    @Published var lastFeedbackID: String?
    @Published var logLimitKB: Int

    // Directory
    @Published var query = "" { didSet { applyFilters() } }
    @Published var kind: SDKLabInterfaceKind? { didSet { applyFilters() } }
    @Published var category: SDKLabCategory? { didSet { applyFilters() } }
    @Published private(set) var filtered: [SDKLabInterface] = SDKLabCatalog.interfaces()

    // Live state of the selected interface
    @Published private(set) var availability: [String: SDKLabAvailability] = [:]
    @Published private(set) var deviceOutput: String = "等待调用"
    @Published private(set) var requestPreview: String = "{}"
    @Published private(set) var deviceStatus: String = ""
    @Published private(set) var deviceBusy = false
    /// The lab page asked the host for fullscreen through `fullscreen`.
    /// While it is on, the lab hides its own navigation bar and the status
    /// bar — the host chrome the action is about.
    @Published private(set) var pageFullscreen = false

    private var waitingForCapabilities = false
    private var panelObserver: NSObjectProtocol?

    /// Posted just before a panel is presented over the lab. A page that is
    /// fullscreen underneath is no longer the current page, so its
    /// fullscreen ends before the panel shows.
    static let panelWillPresent = Notification.Name("DrelSDKLabPanelWillPresent")

    init() {
        logLimitKB = store.limitBytes / 1024
        host.onEvent = { [weak self] event in self?.handle(event) }
        host.onFullscreen = { [weak self] enabled in self?.pageRequestedFullscreen(enabled) }
        panelObserver = NotificationCenter.default.addObserver(
            forName: Self.panelWillPresent, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.pageRequestedFullscreen(false) }
        }
        if let cached = UserDefaults.standard.data(forKey: SDKLabRemoteSkills.cacheKey),
           let skills = try? SDKLabRemoteSkills.decode(cached) {
            remoteSkills = skills
            remoteStatus = "缓存 · \(skills.count) 个"
        }
    }

    deinit {
        if let panelObserver {
            NotificationCenter.default.removeObserver(panelObserver)
        }
    }

    // MARK: - Directory

    private func applyFilters() {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        filtered = interfaces.filter { interface in
            (kind == nil || interface.kind == kind) &&
            (category == nil || interface.category == category) &&
            (needle.isEmpty || "\(interface.name) \(interface.symbol) \(interface.id)".lowercased().contains(needle))
        }
    }

    func select(_ interface: SDKLabInterface) {
        selected = interface
        pageFullscreen = false
        parametersJSON = interface.sampleParametersJSON
        requestPreview = interface.sampleParametersJSON
        deviceOutput = "等待调用"
        deviceStatus = ""
        arm()
    }

    func parametersEdited(_ text: String) {
        parametersJSON = text
        requestPreview = store.limiter.process(text).payload
        arm()
    }

    /// Hands the page the selected interface together with the host's own
    /// values (push key, registered apps). Re-armed whenever the parameters
    /// change so the page always has the current form.
    private func arm() {
        guard let selected else { return }
        host.prepare(
            action: selected.id,
            parametersJSON: parametersJSON,
            label: selected.name,
            layout: selected.presentation,
            contextJSON: SDKLabHostContext.payload(for: selected.id, using: contextDependencies)
        )
    }

    /// Injectable so tests can hand the page a known push key and app list.
    var contextDependencies: SDKLabHostContext.Dependencies = .live

    /// How tall the page's web view is for the selected shape. A video, a
    /// sensor stream or a clipboard needs room to show its result; a plain
    /// call only needs the button.
    var pageHeight: CGFloat {
        guard let selected else { return 44 }
        return selected.presentation.pageHeight
    }

    func refreshCapabilities() {
        // A call before the page reported `ready` would never be answered,
        // yet it used to latch `waitingForCapabilities` and swallow the
        // refresh that follows `ready` (`onAppear` can run first on a slow
        // network). Only ask a ready page.
        guard !waitingForCapabilities, host.isReady else { return }
        waitingForCapabilities = true
        host.webView.evaluateJavaScript("window.drelLab && window.drelLab.callNow('getCapabilities', '{}')", completionHandler: nil)
    }

    // MARK: - Host-run demo steps

    /// Registered apps the「添加到应用页」card can add, those not on the
    /// grid yet first.
    var addToHomeScreenCandidates: [SDKLabHostContext.App] {
        let store = HTMLAppPushActivationStore()
        return SDKLabAddToHomeScreenDemo.ordered(contextDependencies.registeredApps(), isOnGrid: store.contains)
    }

    /// One text parameter of the current form (the reason of a call).
    func textParameter(_ name: String) -> String? {
        guard let data = parametersJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object[name] as? String
    }

    /// Runs a demo step the page cannot make itself and records it exactly
    /// like a page call, so 入参 / 出参 and the call log read the same.
    func recordHostCall(
        action: String, request: String, work: @escaping () async throws -> [String: Any]
    ) {
        guard action == selected?.id else { return }
        handle(SDKLabTapEvent(kind: .request, action: action, payload: request, durationMs: nil, pageTruncated: false, originalChars: request.count))
        Task { @MainActor in
            do {
                let payload = try await work()
                // The envelope a Bridge answer carries: `{ success, data }`.
                handle(Self.event(.response, action: action, payload: Self.json(["success": true, "data": payload])))
            } catch {
                handle(Self.event(.error, action: action, payload: Self.json(["error": error.localizedDescription])))
            }
        }
    }

    private static func event(_ kind: SDKLabTapEvent.Kind, action: String, payload: String) -> SDKLabTapEvent {
        SDKLabTapEvent(kind: kind, action: action, payload: payload, durationMs: nil, pageTruncated: false, originalChars: payload.count)
    }

    private static func json(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    /// `fullscreen` reached the host: the lab chrome follows the page.
    func pageRequestedFullscreen(_ enabled: Bool) {
        guard enabled != pageFullscreen else { return }
        pageFullscreen = enabled
        if !enabled, selected?.id == "fullscreen" {
            deviceStatus = "已退出全屏，导航栏和状态栏已恢复"
        }
    }

    /// What the host said about this action, or the catalogue's shipped fact.
    var selectedSupport: SDKLabSupport {
        guard let selected else { return .unknown }
        if let live = availability[selected.id] {
            return live.isAvailable ? .available : .unavailable(reason: live.reason)
        }
        return selected.support
    }

    // MARK: - Events from the page

    private func handle(_ event: SDKLabTapEvent) {
        switch event.kind {
        case .ready:
            refreshCapabilities()
        case .request:
            append(action: event.action, direction: .request, status: "已发送", durationMs: nil, payload: event.payload)
            if event.action == selected?.id {
                deviceBusy = true
                requestPreview = store.limiter.process(event.payload).payload
                deviceStatus = "调用中…"
            }
        case .response:
            if event.action == "getCapabilities", waitingForCapabilities,
               let data = event.payload.data(using: .utf8),
               let result = try? JSONSerialization.jsonObject(with: data) {
                availability = SDKLabCatalog.availability(fromResult: result)
                waitingForCapabilities = false
            }
            append(action: event.action, direction: .response, status: "成功", durationMs: event.durationMs, payload: event.payload)
            if event.action == selected?.id {
                deviceOutput = store.limiter.process(event.payload).payload
                deviceStatus = "Drel 已返回"
            }
        case .error:
            append(action: event.action, direction: .response, status: "失败", durationMs: event.durationMs, payload: event.payload)
            if event.action == selected?.id {
                deviceOutput = store.limiter.process(event.payload).payload
                deviceStatus = SDKLabViewModel.verdict(forError: event.payload)
            }
        }
        if event.action == selected?.id { deviceBusy = false }
    }

    /// Turns the raw rejection into the reason the user reads first.
    static func verdict(forError payload: String) -> String {
        let lowered = payload.lowercased()
        if lowered.contains("not enabled by the host policy") { return "当前 Drel 版本或构建未开放这项能力" }
        if lowered.contains("unsupported action") { return "当前 Drel 版本不认识这个动作" }
        if lowered.contains("gesture") { return "需要先在页面上点一下" }
        if lowered.contains("permission") || lowered.contains("denied") { return "权限未授予" }
        return "调用失败"
    }

    private func append(
        action: String,
        direction: SDKLabLogEntry.Direction,
        status: String,
        durationMs: Int?,
        payload: String
    ) {
        store.add(action: action, direction: direction, status: status, durationMs: durationMs, rawPayload: payload)
        logs = store.entries
    }

    func setLogLimit(kilobytes: Int) {
        logLimitKB = kilobytes
        store.limitBytes = kilobytes * 1024
    }

    func clearLogs() {
        store.clear()
        logs = []
    }

    // MARK: - Copy

    func copyUsage(for interface: SDKLabInterface) {
        UIPasteboard.general.string = interface.usageText(version: version)
    }

    func copySkillURL(for interface: SDKLabInterface) {
        guard let url = version.skillURL(id: interface.id) else {
            remoteStatus = L10n.tr("web_access.invalid_url")
            return
        }
        UIPasteboard.general.string = url.absoluteString
    }

    // MARK: - Remote skills

    func fetchSkills(latest: Bool) {
        guard let url = version.skillIndexURL(latest: latest) else {
            remoteStatus = L10n.tr("web_access.invalid_url")
            return
        }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        remoteStatus = latest ? "拉取最新…" : "拉取 v\(version.sdkVersion)…"
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let label = latest ? "最新" : "v\(self.version.sdkVersion)"
                if let data, (response as? HTTPURLResponse)?.statusCode == 200,
                   let skills = try? SDKLabRemoteSkills.decode(data) {
                    self.remoteSkills = skills
                    self.remoteStatus = "官网 Skill（\(label)）· \(skills.count) 个"
                    if !latest { UserDefaults.standard.set(data, forKey: SDKLabRemoteSkills.cacheKey) }
                } else {
                    let reason = error?.localizedDescription ?? "HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"
                    self.remoteStatus = "官网 Skill 列表暂不可用（\(reason)）"
                }
            }
        }.resume()
    }

    // MARK: - Export & feedback

    func exportURL() -> URL? {
        guard let data = try? store.exportJSON(appVersion: version.appVersion, build: version.build, sdkVersion: version.sdkVersion) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("drel-sdk-lab-\(Int(Date().timeIntervalSince1970)).json")
        try? data.write(to: url, options: .atomic)
        return url
    }

    /// Posts the sanitized entries to the official Worker (D1). Entries are
    /// dropped oldest-first until the body fits the 64 KB budget.
    func sendFeedback(message: String) {
        guard let deviceKey = OfficialPushIdentityStore.shared.currentIfAvailable(), !deviceKey.isEmpty else {
            feedbackStatus = "未配对官方设备密钥，无法反馈"
            return
        }
        guard let report = try? store.report(appVersion: version.appVersion, build: version.build, sdkVersion: version.sdkVersion, message: message),
              let entries = report["entries"] as? [[String: Any]], !entries.isEmpty else {
            feedbackStatus = "没有可反馈的日志"
            return
        }
        guard let body = Self.feedbackBody(
            report: report,
            os: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
            deviceModel: UIDevice.current.model,
            limitBytes: Self.feedbackLimitBytes
        ) else {
            feedbackStatus = "反馈内容超过 64 KB，无法提交"
            return
        }
        feedbackStatus = "反馈中…"
        URLSession.shared.dataTask(with: Self.feedbackRequest(body: body, deviceKey: deviceKey)) { [weak self] data, response, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let http = response as? HTTPURLResponse
                let status = http?.statusCode ?? 0
                let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                if (200..<300).contains(status), let id = json?["id"] as? String {
                    self.lastFeedbackID = id
                    self.feedbackStatus = "反馈编号 \(id)"
                } else {
                    self.feedbackStatus = Self.feedbackFailure(
                        status: status,
                        transportError: error?.localizedDescription,
                        serverError: json?["error"] as? String,
                        retryAfter: http?.value(forHTTPHeaderField: "Retry-After")
                    )
                }
            }
        }.resume()
    }

    /// Serializes the report and drops the oldest entries first until the
    /// body fits `limitBytes`. The device key is never part of the body.
    static func feedbackBody(report: [String: Any], os: String, deviceModel: String, limitBytes: Int) -> Data? {
        guard let allEntries = report["entries"] as? [[String: Any]] else { return nil }
        var payload = report
        payload["os"] = os
        payload["deviceModel"] = deviceModel
        var kept = allEntries
        while true {
            payload["entries"] = kept
            guard let candidate = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
            if candidate.count <= limitBytes { return candidate }
            guard !kept.isEmpty else { return nil }
            kept.removeFirst()
        }
    }

    /// The Worker reads the paired device key only from the Authorization
    /// header (`Bearer`), so the key travels there and nowhere else.
    static func feedbackRequest(body: Data, deviceKey: String) -> URLRequest {
        var request = URLRequest(url: SDKLabVersion.feedbackURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(deviceKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = body
        request.timeoutInterval = 20
        return request
    }

    /// Turns a non-2xx reply into readable copy. The Worker answers every
    /// rejection as `{ "error": "..." }`; 429 also carries Retry-After.
    static func feedbackFailure(status: Int, transportError: String?, serverError: String?, retryAfter: String?) -> String {
        if let serverError, !serverError.isEmpty {
            if status == 429, let seconds = retryAfter.flatMap(Double.init), seconds > 0 {
                let minutes = max(1, Int((seconds / 60).rounded()))
                return "反馈失败（429）：\(serverError)，请约 \(minutes) 分钟后再试"
            }
            return "反馈失败（\(status)）：\(serverError)"
        }
        if let transportError { return "反馈失败：\(transportError)" }
        return "反馈失败：HTTP \(status)"
    }
}
