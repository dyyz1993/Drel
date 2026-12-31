import UIKit
import WebBridgeKit

/// UI tests deliver stored-content notifications by seeding them the way the
/// foreground path stores them — `willPresent` runs the same mapper — because
/// an app reinstalled by a test run no longer receives `simctl push` in the
/// foreground. The argument names a JSON file on this Mac: an array of
/// userInfo objects with a `contentRef`. DEBUG and UI testing only; the
/// production launch path never reads it.
extension AppDelegate {

    func seedStoredContentInboxIfRequested() {
        #if DEBUG
        guard ProcessInfo.processInfo.isWebBridgeKitUITesting,
              let argument = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--seed-stored-content-inbox=") })
        else { return }
        let path = String(argument.dropFirst("--seed-stored-content-inbox=".count))
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        Task { @MainActor in
            for item in items {
                let content = UNMutableNotificationContent()
                content.title = item["title"] as? String ?? ""
                content.body = item["body"] as? String ?? ""
                let payload = makeMessagePayload(
                    identifier: (item["messageId"] as? String) ?? UUID().uuidString,
                    userInfo: item, content: content, deliveredAt: Date())
                try? await MessageEngine.shared.receive(payload)
            }
        }
        #endif
    }
}
