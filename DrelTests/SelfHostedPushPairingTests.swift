import XCTest
@testable import Drel

/// Pairing ends by pointing the home card at the server that was just paired.
final class SelfHostedPushPairingTests: XCTestCase {
    private let official = "https://api.drel.app/official_test_identity_0123456789abcdef"

    override func setUp() {
        super.setUp()
        SelfHostedPushConfiguration.remove()
        selectOfficial()
    }

    override func tearDown() {
        SelfHostedPushConfiguration.remove()
        selectOfficial()
        super.tearDown()
    }

    func testPairingSelectsTheRelayThatWasJustPaired() {
        let paired = configuration(kind: .selfHostedDirect, name: "Team Relay")
        paired.save()

        XCTAssertEqual(SelfHostedPushPairing.switchToPairedServer(paired, officialPushURL: official), "Team Relay")
        let active = DrelPushChannelStore.shared.activeChannel(officialPushURL: official)
        XCTAssertEqual(active.kind, .selfHosted)
        XCTAssertEqual(active.pushURL, "https://relay.example.com/\(paired.deviceKey)")

        // Pairing the server that is already active keeps it active.
        XCTAssertEqual(SelfHostedPushPairing.switchToPairedServer(paired, officialPushURL: official), "Team Relay")
        XCTAssertEqual(DrelPushChannelStore.shared.activeChannel(officialPushURL: official).id, active.id)
    }

    /// The home card redraws on the store's change notification alone. When
    /// a relay is removed its selection stays behind while the card falls back
    /// to the official channel, so pairing that relay again has to announce it
    /// even though the stored selection already names it — the UI journey run
    /// twice on one simulator (2027-01-02) left the card on the official
    /// channel the second time.
    func testPairingAnnouncesTheRelayEvenWhenTheStaleSelectionAlreadyNamesIt() {
        let paired = configuration(kind: .selfHostedDirect, name: "Team Relay")
        paired.save()
        let store = DrelPushChannelStore.shared
        let relay = store.channels(officialPushURL: official).first { $0.kind == .selfHosted }!
        store.select(relay)
        SelfHostedPushConfiguration.remove()
        XCTAssertTrue(store.activeChannel(officialPushURL: official).isOfficial, "the card falls back meanwhile")

        var announced = 0
        let observer = NotificationCenter.default.addObserver(
            forName: DrelPushChannelStore.didChangeNotification, object: nil, queue: nil
        ) { _ in announced += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }

        paired.save()
        XCTAssertEqual(SelfHostedPushPairing.switchToPairedServer(paired, officialPushURL: official), "Team Relay")
        XCTAssertEqual(announced, 1)
        XCTAssertEqual(store.activeChannel(officialPushURL: official).id, relay.id)
    }

    func testManagedEncryptedPushIsNotAHomeChannel() {
        let paired = configuration(kind: .managedEncrypted, name: "Managed")
        paired.save()

        XCTAssertNil(SelfHostedPushPairing.switchToPairedServer(paired, officialPushURL: official))
        XCTAssertTrue(DrelPushChannelStore.shared.activeChannel(officialPushURL: official).isOfficial)
    }

    private func selectOfficial() {
        let store = DrelPushChannelStore.shared
        if let channel = store.channels(officialPushURL: official).first(where: { $0.isOfficial }) {
            store.select(channel)
        }
    }

    private func configuration(kind: DrelPushRelayKind, name: String) -> SelfHostedPushConfiguration {
        SelfHostedPushConfiguration(
            name: name,
            serverURL: "https://relay.example.com",
            registrationPath: "/self-hosted/register",
            pairingPath: "/self-hosted/pairings",
            deviceKey: "device_key_0123456789abcdef0123456789",
            relayKind: kind,
            unregisterPath: nil,
            recipientPath: nil,
            deliveryPath: nil,
            envelopeSchema: nil,
            pullPath: nil,
            waitPath: nil,
            requiresPairingToken: nil
        )
    }
}
