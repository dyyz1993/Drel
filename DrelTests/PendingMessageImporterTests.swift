import XCTest
import WebBridgeKit
@testable import Drel

/// Guards the inbox after a pile-up: pushes that arrived while the app was
/// closed are replayed from the notification extension's records when it
/// opens, and each one must keep the time it arrived — not the time of the
/// import — or the whole batch sorts above messages that are really newer.
final class PendingMessageImporterTests: XCTestCase {

    private static let appGroupID = "group.com.webbridgekit.superapp"
    private static let suiteName = "PendingMessageImporterTests"
    private static let storeKey = "SuperCache_Messages"

    private var writtenRecords: [URL] = []

    /// Clears the table for this test only: the shared engine is pointed at
    /// a throwaway store, so the host app's real inbox is never touched.
    override func setUp() async throws {
        try await super.setUp()
        await MessageEngine.shared.setStore(UserDefaultsMessageStore(suiteName: Self.suiteName, key: "messages"))
    }

    override func tearDown() async throws {
        for record in writtenRecords {
            try? FileManager.default.removeItem(at: record)
        }
        UserDefaults.standard.removePersistentDomain(forName: Self.suiteName)
        await MessageEngine.shared.setStore(UserDefaultsMessageStore(key: Self.storeKey))
        try await super.tearDown()
    }

    func testReplayedRecordKeepsItsArrivalTime() async throws {
        let arrivedAt = Date().addingTimeInterval(-3600)
        try writeRecord(fileName: "msg-1700000000000.plist", messageId: "an-hour-ago", deliveredAt: arrivedAt)

        await PendingMessageImporter.importFromAppGroup()

        let messages = await MessageEngine.shared.getMessages()
        // A stored row's own id is a UUID; the push's messageId lives in payload.id.
        let replayed = try XCTUnwrap(messages.first { $0.payload.id == "an-hour-ago" })
        XCTAssertEqual(replayed.receivedAt.timeIntervalSince(arrivedAt), 0, accuracy: 0.002)
    }

    /// The inbox sorts by receive time alone, so pushes landing within the
    /// same second need distinct times to stay in arrival order.
    func testRecordsArrivingWithinOneSecondKeepDistinctTimes() async throws {
        let first = Date(timeIntervalSince1970: 1_700_000_000.25)
        try writeRecord(fileName: "msg-1700000000250.plist", messageId: "first", deliveredAt: first)
        try writeRecord(fileName: "msg-1700000000500.plist", messageId: "second", deliveredAt: first.addingTimeInterval(0.25))
        try writeRecord(fileName: "msg-1700000000750.plist", messageId: "third", deliveredAt: first.addingTimeInterval(0.5))

        await PendingMessageImporter.importFromAppGroup()

        let messages = await MessageEngine.shared.getMessages()
        let receivedAt = Dictionary(messages.map { ($0.payload.id, $0.receivedAt) }, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(try XCTUnwrap(receivedAt["second"]).timeIntervalSince(try XCTUnwrap(receivedAt["first"])), 0.25, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(receivedAt["third"]).timeIntervalSince(try XCTUnwrap(receivedAt["second"])), 0.25, accuracy: 0.001)
    }

    // MARK: - Helpers

    /// Mirrors `NotificationService.recordPayload`: one plist per push in the
    /// App Group, named after the millisecond it arrived.
    private func writeRecord(fileName: String, messageId: String, deliveredAt: Date) throws {
        let directory = try XCTUnwrap(pendingDirectory(), "App Group container is unavailable")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent(fileName)
        let record: [String: Any] = [
            "title": "Queued",
            "body": "Arrived while the app was closed",
            "messageId": messageId,
            "wbkDeliveredAtMs": Int(deliveredAt.timeIntervalSince1970 * 1000)
        ]
        XCTAssertTrue(NSDictionary(dictionary: record).write(to: fileURL, atomically: true))
        writtenRecords.append(fileURL)
    }

    private func pendingDirectory() -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupID)?
            .appendingPathComponent("pending_messages", isDirectory: true)
    }
}
