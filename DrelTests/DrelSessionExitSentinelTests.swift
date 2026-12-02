import XCTest
@testable import Drel

final class DrelSessionExitSentinelTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!
    private var clock: Date!

    override func setUp() {
        super.setUp()
        suiteName = "session-exit-sentinel-tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        clock = Date(timeIntervalSince1970: 1_735_140_000)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func makeSentinel() -> DrelSessionExitSentinel {
        DrelSessionExitSentinel(defaults: defaults, now: { [self] in clock })
    }

    private func advance(_ seconds: TimeInterval) {
        clock = clock.addingTimeInterval(seconds)
    }

    func testFirstLaunchHasNothingToReport() {
        let sentinel = makeSentinel()
        XCTAssertNil(sentinel.checkPreviousSession())
        XCTAssertTrue(sentinel.history().isEmpty)
        XCTAssertEqual(sentinel.report(), "sessionExits: none")
    }

    func testBackgroundTransitionClearsTheMark() {
        let sentinel = makeSentinel()
        sentinel.markActive()
        advance(120)
        sentinel.markBackground()
        advance(600)
        XCTAssertNil(sentinel.checkPreviousSession())
        XCTAssertTrue(sentinel.history().isEmpty)
    }

    func testActiveSessionWithoutBackgroundIsReportedOnce() {
        let sentinel = makeSentinel()
        sentinel.markActive()
        advance(90)
        let record = sentinel.checkPreviousSession()
        XCTAssertNotNil(record)
        XCTAssertEqual(record?.foregroundSeconds, 90)
        XCTAssertNil(record?.lastOpenedAppID)
        XCTAssertEqual(
            record?.hostVersion,
            Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        )
        XCTAssertNil(sentinel.checkPreviousSession(), "the mark must be consumed so one ending is reported once")
        XCTAssertEqual(sentinel.history().count, 1)
    }

    func testOpenedAppIsAttributedToTheAbnormalEnding() {
        let sentinel = makeSentinel()
        sentinel.markActive()
        sentinel.noteOpenedApp("app.vot.example")
        advance(5)
        let record = sentinel.checkPreviousSession()
        XCTAssertEqual(record?.lastOpenedAppID, "app.vot.example")
        XCTAssertEqual(record?.foregroundSeconds, 5)
        XCTAssertTrue(sentinel.report().contains("lastOpenedApp=app.vot.example"))
    }

    func testRepeatedActivationKeepsTheOriginalStartTime() {
        let sentinel = makeSentinel()
        sentinel.markActive()
        let startedAt = clock
        advance(30)
        sentinel.markActive()
        advance(30)
        let record = sentinel.checkPreviousSession()
        XCTAssertEqual(record?.activeSince, startedAt)
        XCTAssertEqual(record?.foregroundSeconds, 60)
    }

    func testHistoryKeepsNewestFirstAndIsCapped() {
        let sentinel = makeSentinel()
        let total = DrelSessionExitSentinel.historyLimit + 3
        for index in 0..<total {
            sentinel.markActive()
            advance(TimeInterval(index + 1))
            XCTAssertNotNil(sentinel.checkPreviousSession())
            sentinel.markBackground()
        }
        let history = sentinel.history()
        XCTAssertEqual(history.count, DrelSessionExitSentinel.historyLimit)
        XCTAssertEqual(history.first?.foregroundSeconds, total)
        XCTAssertEqual(history.last?.foregroundSeconds, total - DrelSessionExitSentinel.historyLimit + 1)
        XCTAssertTrue(sentinel.report().contains("foregroundSeconds=\(total)"))
        for dropped in 1...3 {
            XCTAssertFalse(sentinel.report().contains("foregroundSeconds=\(dropped) "))
        }
    }

    func testClearHistoryRemovesRecords() {
        let sentinel = makeSentinel()
        sentinel.markActive()
        advance(1)
        XCTAssertNotNil(sentinel.checkPreviousSession())
        sentinel.clearHistory()
        XCTAssertTrue(sentinel.history().isEmpty)
        XCTAssertEqual(sentinel.report(), "sessionExits: none")
    }
}
