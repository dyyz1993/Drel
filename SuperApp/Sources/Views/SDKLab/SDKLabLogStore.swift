import Foundation

/// One bridge exchange as shown in the lab: the payload is already
/// sanitized and truncated, so the UI never renders or copies a media blob.
struct SDKLabLogEntry: Identifiable, Codable, Equatable {
    enum Direction: String, Codable {
        case request = "入参"
        case response = "出参"
    }

    let id: UUID
    let timestamp: Date
    let action: String
    let direction: Direction
    let status: String
    let durationMs: Int?
    let payload: String
    let originalBytes: Int
    let sha256: String
    let truncated: Bool

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        action: String,
        direction: Direction,
        status: String,
        durationMs: Int? = nil,
        payload: String,
        originalBytes: Int,
        sha256: String,
        truncated: Bool
    ) {
        self.id = id
        self.timestamp = timestamp
        self.action = action
        self.direction = direction
        self.status = status
        self.durationMs = durationMs
        self.payload = payload
        self.originalBytes = originalBytes
        self.sha256 = sha256
        self.truncated = truncated
    }
}

/// Keeps the most recent exchanges and exports them (sanitized) for feedback.
final class SDKLabLogStore {
    static let maxEntries = 200
    static let limitKey = "sdklab.log.limitBytes"

    private(set) var entries: [SDKLabLogEntry] = []
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var limitBytes: Int {
        get {
            let stored = defaults.object(forKey: SDKLabLogStore.limitKey) as? Int
            return SDKLabPayloadLimiter(limitBytes: stored ?? SDKLabPayloadLimiter.defaultLimit).limitBytes
        }
        set { defaults.set(SDKLabPayloadLimiter(limitBytes: newValue).limitBytes, forKey: SDKLabLogStore.limitKey) }
    }

    var limiter: SDKLabPayloadLimiter { SDKLabPayloadLimiter(limitBytes: limitBytes) }

    @discardableResult
    func add(
        action: String,
        direction: SDKLabLogEntry.Direction,
        status: String,
        durationMs: Int? = nil,
        rawPayload: String
    ) -> SDKLabLogEntry {
        let output = limiter.process(rawPayload)
        let entry = SDKLabLogEntry(
            action: action,
            direction: direction,
            status: status,
            durationMs: durationMs,
            payload: output.payload,
            originalBytes: output.originalBytes,
            sha256: output.sha256,
            truncated: output.truncated
        )
        entries.append(entry)
        if entries.count > SDKLabLogStore.maxEntries {
            entries.removeFirst(entries.count - SDKLabLogStore.maxEntries)
        }
        return entry
    }

    func clear() {
        entries.removeAll()
    }

    /// Sanitized entries plus version headers, for sharing or feedback.
    func report(appVersion: String, build: String, sdkVersion: String, message: String?) throws -> [String: Any] {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let encodedEntries = try encoder.encode(entries)
        var report: [String: Any] = [
            "appVersion": appVersion,
            "build": build,
            "sdkVersion": sdkVersion,
            "entries": try JSONSerialization.jsonObject(with: encodedEntries)
        ]
        if let message, !message.isEmpty { report["message"] = message }
        return report
    }

    func exportJSON(appVersion: String, build: String, sdkVersion: String) throws -> Data {
        var report = try self.report(appVersion: appVersion, build: build, sdkVersion: sdkVersion, message: nil)
        report["exportedAt"] = ISO8601DateFormatter().string(from: Date())
        return try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
    }
}
