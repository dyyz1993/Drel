import XCTest
@testable import Drel

final class InboxGroupDeletionTests: XCTestCase {
    private struct Group: InboxDeletionGroup {
        let identifier: String
        let name: String
        let messageIDs: [String]
    }

    private let first = Group(identifier: "a", name: "Alerts", messageIDs: ["a1", "a2"])
    private let second = Group(identifier: "b", name: "Alerts", messageIDs: ["b1"])

    func testReorderWhilePromptIsVisibleKeepsTheOriginalGroupEvenWithDuplicateTitles() throws {
        let deletion = try XCTUnwrap(InboxGroupDeletion(
            groupID: first.identifier, channelID: "official", groups: [first, second]
        ))
        XCTAssertEqual(deletion.title, first.name)
        XCTAssertEqual(deletion.count, 2)
        XCTAssertEqual(deletion.confirmedIDs(channelID: "official", groups: [second, first]), ["a1", "a2"])
    }

    func testNewArrivalsAreExcludedAndMovedRecordsAreLeftAlone() throws {
        let deletion = try XCTUnwrap(InboxGroupDeletion(
            groupID: first.identifier, channelID: "official", groups: [first, second]
        ))
        let updated = Group(identifier: first.identifier, name: first.name, messageIDs: ["a3", "a1"])
        let other = Group(identifier: second.identifier, name: second.name, messageIDs: ["a2", "b1"])
        XCTAssertEqual(deletion.confirmedIDs(channelID: "official", groups: [other, updated]), ["a1"])
    }

    func testChangingChannelsCancelsDeletionEvenIfIDsMatch() throws {
        let deletion = try XCTUnwrap(InboxGroupDeletion(
            groupID: first.identifier, channelID: "official", groups: [first]
        ))
        XCTAssertTrue(deletion.confirmedIDs(channelID: "self-hosted", groups: [first]).isEmpty)
    }

    func testRemovedGroupDoesNotDeleteTheGroupNowAtItsIndex() throws {
        let deletion = try XCTUnwrap(InboxGroupDeletion(
            groupID: first.identifier, channelID: "official", groups: [first, second]
        ))
        XCTAssertTrue(deletion.confirmedIDs(channelID: "official", groups: [second]).isEmpty)
    }

    func testStaleHeaderOrEmptyGroupDoesNotPresentAPrompt() {
        let empty = Group(identifier: first.identifier, name: first.name, messageIDs: [])
        XCTAssertNil(InboxGroupDeletion(groupID: first.identifier, channelID: "official", groups: [second]))
        XCTAssertNil(InboxGroupDeletion(groupID: first.identifier, channelID: "official", groups: [empty]))
    }
}
