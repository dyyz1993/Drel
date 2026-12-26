import XCTest
@testable import Drel

final class PushNotificationIdentityTests: XCTestCase {
    private let aliases = PushNotificationIdentity.aliases(officialBaseURL: "https://API.example")
    private let relay = "drel.selfhosted.https://a.example"

    private func identity(_ info: [String: String]) -> PushNotificationIdentity? {
        PushNotificationIdentity(info, aliases: aliases)
    }

    func testWithdrawalCannotRemoveOtherSourcesWithTheSameID() throws {
        let target = try XCTUnwrap(identity(["id": "42", "drelSourceChannel": relay]))
        let delivered = [
            ["id": "42"],
            ["id": "42", "drelSourceChannel": relay],
            ["id": "42", "drelSourceChannel": "drel.selfhosted.https://b.example"],
            ["id": "99", "drelSourceChannel": relay]
        ]
        XCTAssertEqual(delivered.indices.filter { identity(delivered[$0]) == target }, [1])
    }

    func testLegacyTagsMatchOnlyTheOfficialOrigin() throws {
        let official = try XCTUnwrap(identity(["id": "42"]))
        for source in ["apns", "official", "drel.official", "drel.selfhosted.https://api.example"] {
            XCTAssertEqual(identity(["id": "42", "channel": source]), official)
        }
        XCTAssertNotEqual(identity(["id": "42", "channel": "bark"]), official)
        XCTAssertNotEqual(identity(["id": "42", "channel": "drel.selfhosted.https://api.example.other"]), official)
    }

    func testStampedSourceTakesPrecedenceOverChannel() throws {
        let target = try XCTUnwrap(identity(["id": "42", "channel": relay]))
        XCTAssertEqual(identity(["id": "42", "channel": "apns", "drelSourceChannel": relay]), target)
    }

    func testMissingOrEmptyIDCannotCreateWithdrawal() {
        XCTAssertNil(identity([:]))
        XCTAssertNil(identity(["id": ""]))
    }
}
