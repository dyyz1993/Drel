import UIKit
import UserNotifications
import WebBridgeKit

extension AppDelegate {

    /// Maps a delivered notification into an inbox message. `deliveredAt` is
    /// the system's arrival time (`UNNotification.date`), so a banner tapped
    /// long after it arrived still lands on the moment it arrived.
    func makeMessagePayload(
        identifier: String,
        userInfo: [AnyHashable: Any],
        content: UNNotificationContent,
        deliveredAt: Date? = nil
    ) -> MessagePayload {
        NotificationPayloadMapper.makePayload(
            identifier: identifier,
            userInfo: userInfo,
            fallbacks: NotificationPayloadMapper.ContentFallbacks(
                title: content.title,
                body: content.body,
                subtitle: content.subtitle,
                badge: content.badge?.intValue
            ),
            deliveredAt: deliveredAt
        )
    }
}
