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

    @Published private(set) var capabilities: [SDKLabCapability] = SDKLabCatalog.capabilities()
    @Published private(set) var logs: [SDKLabLogEntry] = []
    @Published var selectedID: String?
    @Published var parametersJSON: String = "{}"
    @Published private(set) var remoteSkills: [SDKLabRemoteSkill] = []
    @Published var remoteStatus: String = ""
    @Published var feedbackStatus: String = ""
    @Published var lastFeedbackID: String?
    @Published var logLimitKB: Int

    private var availability: [String: SDKLabAvailability] = [:] {
        didSet { applyAvailability() }
    }
    private var waitingForCapabilities = false

    init() {
        logLimitKB = store.limitBytes / 1024
        host.onEvent = { [weak self] event in self?.handle(event) }
        if let cached = UserDefaults.standard.data(forKey: SDKLabRemoteSkills.cacheKey),
           let skills = try? SDKLabRemoteSkills.decode(cached) {
            remoteSkills = skills
            remoteStatus = "缓存 · \(skills.count) 个"
        }
    }

    var selected: SDKLabCapability? {
        guard let selectedID else { return nil }
        return capabilities.first { $0.id == selectedID }
    }

    // MARK: - Capabilities

    func select(_ capability: SDKLabCapability) {
        selectedID = capability.id
        parametersJSON = capability.sampleParametersJSON
        armSelected()
    }

    /// Pushes the current parameter JSON to the page's call button.
    func armSelected() {
        guard let selected else { return }
        host.prepare(action: selected.id, parametersJSON: parametersJSON, label: selected.displayName)
    }

    private func applyAvailability() {
        capabilities = capabilities.map { capability in
            var copy = capability
            copy.availability = availability[capability.id] ?? SDKLabAvailability(info: ["supported": false])
            return copy
        }
    }

    func refreshCapabilities() {
        guard !waitingForCapabilities else { return }
        waitingForCapabilities = true
        host.webView.evaluateJavaScript("window.drelLab && window.drelLab.callNow('getCapabilities', '{}')", completionHandler: nil)
    }

    // MARK: - Events from the page

    private func handle(_ event: SDKLabTapEvent) {
        switch event.kind {
        case .ready:
            refreshCapabilities()
        case .request:
            append(action: event.action, direction: .request, status: "等待响应", durationMs: nil, payload: event.payload)
        case .response:
            if event.action == "getCapabilities", waitingForCapabilities,
               let data = event.payload.data(using: .utf8),
               let result = try? JSONSerialization.jsonObject(with: data) {
                availability = SDKLabCatalog.availability(fromResult: result)
                waitingForCapabilities = false
            }
            append(action: event.action, direction: .response, status: "成功", durationMs: event.durationMs, payload: event.payload)
        case .error:
            append(action: event.action, direction: .response, status: "失败", durationMs: event.durationMs, payload: event.payload)
        }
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

    func copyUsage(for capability: SDKLabCapability) {
        UIPasteboard.general.string = capability.usageText(version: version)
    }

    func copySkillURL(for capability: SDKLabCapability) {
        UIPasteboard.general.string = version.skillURL(id: capability.id).absoluteString
    }

    // MARK: - Remote skills

    func fetchSkills(latest: Bool) {
        var request = URLRequest(url: version.skillIndexURL(latest: latest))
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
                    self.remoteStatus = "官网 Skill 列表暂不可用（\(reason)），接口未上线时显示此提示；当前\(self.remoteSkills.isEmpty ? "无" : "显示缓存")"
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
        guard var report = try? store.report(appVersion: version.appVersion, build: version.build, sdkVersion: version.sdkVersion, message: message),
              let entries = report["entries"] as? [[String: Any]] else {
            feedbackStatus = "没有可反馈的日志"
            return
        }
        var kept = entries
        var body = Data()
        func encode(_ list: [[String: Any]]) -> Data? {
            var payload = report
            payload["entries"] = list
            payload["device_key"] = deviceKey
            payload["os"] = "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
            payload["deviceModel"] = UIDevice.current.model
            return try? JSONSerialization.data(withJSONObject: payload)
        }
        while !kept.isEmpty {
            guard let candidate = encode(kept) else { break }
            if candidate.count <= Self.feedbackLimitBytes { body = candidate; break }
            kept.removeFirst()
        }
        guard !body.isEmpty else {
            feedbackStatus = "反馈内容超过 64 KB，已清空日志后重试"
            return
        }
        var request = URLRequest(url: SDKLabVersion.feedbackURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        request.timeoutInterval = 20
        feedbackStatus = "反馈中…"
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                if (200..<300).contains(status), let id = json?["id"] as? String {
                    self.lastFeedbackID = id
                    self.feedbackStatus = "反馈编号 \(id)"
                } else {
                    let reason = error?.localizedDescription ?? (json?["error"] as? String) ?? "HTTP \(status)"
                    self.feedbackStatus = "反馈失败：\(reason)"
                }
            }
        }.resume()
    }
}
