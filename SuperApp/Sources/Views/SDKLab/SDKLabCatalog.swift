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

/// One native action the lab can call, merged with the runtime verdict.
struct SDKLabCapability: Identifiable, Equatable {
    struct Parameter: Equatable {
        let name: String
        let type: String
        let required: Bool
        let defaultValue: String?
        let description: String
        let options: [String]?
    }

    let id: String
    let category: String
    let displayName: String
    let summary: String
    let parameters: [Parameter]
    let requiredPermissions: [String]
    var availability: SDKLabAvailability?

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
        var lines = ["// \(displayName) (\(id)) — \(summary)"]
        if !parameters.isEmpty {
            lines.append("// 参数")
            for parameter in parameters {
                let fallback = parameter.defaultValue.map { " 默认 \($0)" } ?? ""
                let options = parameter.options.map { " 可选 \($0.joined(separator: "|"))" } ?? ""
                lines.append("//   \(parameter.name): \(parameter.type)\(parameter.required ? " 必填" : "")\(fallback)\(options) — \(parameter.description)")
            }
        }
        if !requiredPermissions.isEmpty {
            lines.append("// 需要能力: \(requiredPermissions.joined(separator: ", "))")
        }
        lines.append("BarkBridge.callNative('\(id)', \(sampleParametersJSON))")
        lines.append("// \(version.userAgentSuffix)")
        return lines.joined(separator: "\n")
    }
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
            return "宿主未开放（allowlist）"
        }
        if let systemPermission, ["denied", "restricted"].contains(systemPermission) { return "系统权限 \(systemPermission)" }
        if let capability { return "可用 · \(capability)" }
        return "可用"
    }
}

enum SDKLabCatalog {
    /// All registered actions grouped by category, with sample parameters.
    static func capabilities() -> [SDKLabCapability] {
        HandlerMetaRegistry.registerAll()
        return HandlerRegistry.shared.allHandlers()
            .filter { $0.action != "gesture" }
            .sorted { ($0.category.rawValue, $0.action) < ($1.category.rawValue, $1.action) }
            .map { meta in
                SDKLabCapability(
                    id: meta.action,
                    category: meta.category.displayName,
                    displayName: meta.displayName,
                    summary: meta.description,
                    parameters: meta.parameters.map {
                        SDKLabCapability.Parameter(
                            name: $0.name, type: $0.type.rawValue, required: $0.required,
                            defaultValue: $0.defaultValue, description: $0.description, options: $0.options)
                    },
                    requiredPermissions: meta.requiredPermissions
                )
            }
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
