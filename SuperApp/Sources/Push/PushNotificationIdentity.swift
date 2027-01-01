import Foundation
import WebBridgeKit

/// APNs request identifiers need not equal the sender's replacement ID.
/// Keep the wire ID scoped to its source, just like the message store.
struct PushNotificationIdentity: Equatable {
    let id: String
    let channel: String

    static func aliases(officialBaseURL: String) -> [String: String] {
        // During the edge migration some official records carried a relay tag.
        [
            "official": "apns",
            "drel.official": "apns",
            "drel.selfhosted.\(officialBaseURL.lowercased())": "apns"
        ]
    }

    init?(_ userInfo: [AnyHashable: Any], aliases: [String: String]) {
        guard let wireID = userInfo["id"] as? String, !wireID.isEmpty else { return nil }
        let source = NotificationPayloadMapper.sourceChannel(in: userInfo)
        id = wireID
        channel = aliases[source] ?? source
    }
}
