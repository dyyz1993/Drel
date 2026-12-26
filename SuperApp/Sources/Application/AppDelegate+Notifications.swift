import UIKit
import UserNotifications
import WebBridgeKit

extension AppDelegate: UNUserNotificationCenterDelegate {
    private static let copyNotificationCategoryIdentifier = "DREL_COPY"
    private static let copyNotificationActionIdentifier = "DREL_COPY_ACTION"

    // MARK: - Push Notifications

    @objc func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let tokenParts = deviceToken.map { data in String(format: "%02.2hhx", data) }
        _ = tokenParts.joined()
        PushNotificationManager.shared.didRegisterForRemoteNotifications(withDeviceToken: deviceToken)

        // 将 Token 发送给服务器
        // APIKeyManager.shared.updateDeviceToken(token)
    }

    @objc func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        PushNotificationManager.shared.didFailToRegisterForRemoteNotifications(error: error)
    }

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let request = notification.request
        // Consumer-side decryption: do not trust the NSE's modified
        // userInfo to survive delivery — decrypt here if the wire envelope
        // is still present.
        let wireUserInfo = PushCipher.decryptingUserInfoIfEncrypted(request.content.userInfo)
        Task {
            DrelPushAppCatalogCoordinator.shared.activateIfTrusted(userInfo: wireUserInfo)
            let payload = makeMessagePayload(
                identifier: request.identifier,
                userInfo: wireUserInfo,
                content: request.content,
                deliveredAt: notification.date
            )
            try? await MessageEngine.shared.receive(payload)
        }

        let mode = notification.request.content.userInfo["mode"] as? String
        // passive 静默语义对齐：apns interruption-level=passive 的推送在前台
        // 同样不弹横幅（catalog 被动通知卡发的是 level 而非 mode）。
        if mode == "silent" || mode == "passive"
            || notification.request.content.interruptionLevel == .passive {
            completionHandler([])
            return
        }

        // Bark parity: foreground notifications present silently. The iOS
        // foreground pipeline mangles named sounds every way we tried
        // (SystemSound rejects AAC, AVAudioPlayer plays silently, .sound
        // falls back to the default tone), and Bark itself returns plain
        // .alert here. Named sounds play via the system path when the app
        // is backgrounded or locked — the normal push usage.
        completionHandler([.banner, .list, .badge])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let userInfo = PushCipher.decryptingUserInfoIfEncrypted(
            response.notification.request.content.userInfo
        )
        let content = response.notification.request.content
        var routingInfo = userInfo
        routingInfo["title"] = userInfo["title"] as? String ?? content.title
        routingInfo["body"] = userInfo["body"] as? String ?? content.body

        let isCopyAction = response.actionIdentifier == Self.copyNotificationActionIdentifier
        if !isCopyAction {
            markSceneLaunchDestination(true)
        }

        // Record the message into the inbox FIRST, then copy or route. If routing
        // fires before the message is stored, focusMessage finds nothing and the
        // user lands on the inbox list instead of the detail page.
        Task { [weak self] in
            DrelPushAppCatalogCoordinator.shared.activateIfTrusted(userInfo: userInfo)
            let payload = self?.makeMessagePayload(
                identifier: response.notification.request.identifier,
                userInfo: userInfo,
                content: content,
                deliveredAt: response.notification.date
            )
            if let payload {
                try? await MessageEngine.shared.receive(payload)
            }

            // Tapping a banner points the whole channel context (inbox view
            // and in-app sending) at the channel the message came from, so
            // focusMessage always finds the record and the follow-up send
            // action stays in the same channel. Switching re-scopes the
            // inbox synchronously via DrelPushChannelStore.didChange.
            await MainActor.run { [weak self] in
                let messageChannel = NotificationPayloadMapper.sourceChannel(in: userInfo)
                DrelPushChannelStore.shared.selectChannelForMessageChannel(messageChannel)
                guard let self else { return }
                if isCopyAction {
                    let copyValue = (userInfo["copy"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    UIPasteboard.general.string = copyValue?.isEmpty == false ? copyValue : content.body
                    HUDService.shared.showSuccess(withStatus: "内容已复制")
                } else {
                    PushNotificationManager.shared.handleNotificationTap(
                        userInfo: routingInfo,
                        rootViewController: self.window?.rootViewController
                    )
                }
            }
        }

        completionHandler()
    }

    @objc func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        let isDelete = (userInfo["delete"] as? Bool) == true
            || (userInfo["delete"] as? String) == "1"
            || (userInfo["delete"] as? NSNumber)?.boolValue == true
        let aliases = DrelGatewayConfiguration.messageChannelAliases
        guard isDelete, let target = PushNotificationIdentity(userInfo, aliases: aliases) else {
            completionHandler(.noData)
            return
        }

        UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
            let identifiers = notifications.compactMap { notification -> String? in
                let info = notification.request.content.userInfo
                guard PushNotificationIdentity(info, aliases: aliases) == target else { return nil }
                return notification.request.identifier
            }
            if !identifiers.isEmpty {
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
            }
        }

        let payload = NotificationPayloadMapper.makePayload(
            identifier: target.id,
            userInfo: userInfo,
            fallbacks: .init(
                title: userInfo["title"] as? String ?? "",
                body: userInfo["body"] as? String ?? "",
                subtitle: userInfo["subtitle"] as? String,
                badge: nil
            )
        )
        Task {
            try? await MessageEngine.shared.receive(payload)
            completionHandler(.newData)
        }
    }

    static func registerNotificationActions() {
        let copy = UNNotificationAction(
            identifier: copyNotificationActionIdentifier,
            title: "复制",
            options: [.foreground]
        )
        let category = UNNotificationCategory(
            identifier: copyNotificationCategoryIdentifier,
            actions: [copy],
            intentIdentifiers: [],
            options: []
        )
        UNUserNotificationCenter.current().setNotificationCategories([category])
    }

    /// Re-registers an already-authorized installation on launch. iOS rotates
    /// APNs tokens across reinstalls, but a cold launch must never cause the
    /// notification permission sheet to appear before the developer has seen
    /// their local push address and chosen “启用通知”.
    static func refreshPushRegistration() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized
                    || settings.authorizationStatus == .provisional
                    || settings.authorizationStatus == .ephemeral else {
                return
            }

            DispatchQueue.main.async {
                if let selfHosted = SelfHostedPushConfiguration.load() {
                    // A self-hosted choice must never silently register this
                    // APNs token with api.drel.app on launch or token refresh.
                    PushNotificationManager.shared.activateSelfHostedPush(
                        importPayload: selfHosted.reconnectImportPayload()
                    ) { _ in }
                    return
                }
                guard let identity = try? OfficialPushIdentityStore.shared.currentOrMigrateToShortIdentity() else { return }
                let serverURL = ServerConfigManager.shared.getActiveBaseURL()
                    ?? UserDefaults.standard.string(forKey: "com.webbridgekit.bark.server")
                    ?? "https://api.drel.app"
                PushNotificationManager.shared.activateOfficialPush(serverURL: serverURL, key: identity) { _ in }
            }
        }
    }
}
