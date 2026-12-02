import Foundation
import os
import WebBridgeKit

/// Detects process endings that leave no crash log behind. `CrashLogManager`
/// only sees signals and exceptions; jetsam, watchdog and SIGKILL terminate
/// the process without running any handler. A foreground session writes an
/// active mark, the background transition clears it, and the next cold launch
/// records every mark that was never cleared together with the HTML app that
/// was opened last, so a "returned to the Home Screen" report can be told
/// apart from a crash that produced a report.
struct DrelSessionExitSentinel {
    struct Record: Codable, Equatable, Identifiable, Sendable {
        let id: String
        let detectedAt: Date
        let activeSince: Date
        let foregroundSeconds: Int
        let lastOpenedAppID: String?
        let availableMemoryMB: Int?
        let hostVersion: String
        let hostBuild: String
    }

    private struct ActiveMark: Codable, Equatable {
        let id: String
        let activeSince: Date
        var lastOpenedAppID: String?
        var availableMemoryMB: Int?
        let hostVersion: String
        let hostBuild: String
    }

    static let shared = DrelSessionExitSentinel()
    static let historyLimit = 10

    private let defaults: UserDefaults
    private let now: () -> Date
    private let activeMarkKey = "drel.sessionExit.activeMark"
    private let historyKey = "drel.sessionExit.history"

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
    }

    /// Cold launch only: report the previous session if it never reached the
    /// background, then drop the mark so one ending is reported exactly once.
    @discardableResult
    func checkPreviousSession() -> Record? {
        guard let mark = activeMark() else { return nil }
        let detectedAt = now()
        let record = Record(
            id: mark.id,
            detectedAt: detectedAt,
            activeSince: mark.activeSince,
            foregroundSeconds: max(0, Int(detectedAt.timeIntervalSince(mark.activeSince))),
            lastOpenedAppID: mark.lastOpenedAppID,
            availableMemoryMB: mark.availableMemoryMB,
            hostVersion: mark.hostVersion,
            hostBuild: mark.hostBuild
        )
        setActiveMark(nil)

        var updated = history()
        updated.insert(record, at: 0)
        if updated.count > Self.historyLimit {
            updated.removeLast(updated.count - Self.historyLimit)
        }
        setHistory(updated)

        Log.error(
            "Previous session ended while active without reaching the background "
                + "(foreground \(record.foregroundSeconds)s, last app \(record.lastOpenedAppID ?? "none"))",
            category: .general
        )
        return record
    }

    /// Repeated activations (Control Center, notification shade) keep the
    /// original start time so the foreground duration stays meaningful.
    func markActive() {
        guard activeMark() == nil else { return }
        let info = Bundle.main.infoDictionary ?? [:]
        setActiveMark(ActiveMark(
            id: UUID().uuidString,
            activeSince: now(),
            lastOpenedAppID: nil,
            availableMemoryMB: Self.availableMemoryMB(),
            hostVersion: info["CFBundleShortVersionString"] as? String ?? "unknown",
            hostBuild: info["CFBundleVersion"] as? String ?? "unknown"
        ))
    }

    func markBackground() {
        setActiveMark(nil)
    }

    /// Remembers the HTML app most recently opened so an abnormal ending can
    /// be attributed without any crash report.
    func noteOpenedApp(_ appID: String) {
        guard var mark = activeMark() else { return }
        mark.lastOpenedAppID = appID
        mark.availableMemoryMB = Self.availableMemoryMB()
        setActiveMark(mark)
    }

    func history() -> [Record] {
        guard let data = defaults.data(forKey: historyKey),
              let records = try? JSONDecoder().decode([Record].self, from: data) else {
            return []
        }
        return records
    }

    func clearHistory() {
        defaults.removeObject(forKey: historyKey)
    }

    /// Plain-text section appended to the copied diagnostics report.
    func report() -> String {
        let records = history()
        guard !records.isEmpty else {
            return "sessionExits: none"
        }
        let formatter = ISO8601DateFormatter()
        let lines = records.map { record -> String in
            let fields = [
                "detectedAt=\(formatter.string(from: record.detectedAt))",
                "activeSince=\(formatter.string(from: record.activeSince))",
                "foregroundSeconds=\(record.foregroundSeconds)",
                "lastOpenedApp=\(record.lastOpenedAppID ?? "none")",
                "availableMemoryMB=\(record.availableMemoryMB.map(String.init) ?? "unknown")",
                "host=\(record.hostVersion)+\(record.hostBuild)"
            ]
            return "  " + fields.joined(separator: " ")
        }
        return "sessionExits:\n" + lines.joined(separator: "\n")
    }

    // MARK: - Storage

    private func activeMark() -> ActiveMark? {
        guard let data = defaults.data(forKey: activeMarkKey) else { return nil }
        return try? JSONDecoder().decode(ActiveMark.self, from: data)
    }

    private func setActiveMark(_ mark: ActiveMark?) {
        guard let mark, let data = try? JSONEncoder().encode(mark) else {
            defaults.removeObject(forKey: activeMarkKey)
            return
        }
        defaults.set(data, forKey: activeMarkKey)
    }

    private func setHistory(_ records: [Record]) {
        guard let data = try? JSONEncoder().encode(records) else { return }
        defaults.set(data, forKey: historyKey)
    }

    /// Per-process jetsam headroom at the moment the app was noted; a small
    /// number next to an abnormal exit points at memory pressure.
    private static func availableMemoryMB() -> Int? {
        let bytes = os_proc_available_memory()
        guard bytes > 0 else { return nil }
        return Int(bytes / 1_048_576)
    }
}
