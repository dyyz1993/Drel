import UIKit
import UserNotifications
import WebBridgeKit
#if DEBUG
import Network
#endif

extension AppDelegate {
    // Favorites and history persist in Realm independently of UserDefaults.
    // Missing fixture flags must never trigger a reset of either store.
    static func prepareLaunchData(isUITesting: Bool) {
        #if DEBUG
        DrelSelfHostedUITestFixture.startIfRequested()
        OfflineVOTUITestFixture.installIfRequested()
        if ProcessInfo.processInfo.arguments.contains("--reset-app-catalog-activations") {
            let activationStore = HTMLAppPushActivationStore()
            [
                "dev.drel.data-template",
                "dev.drel.offline-demo",
                "dev.drel.offline-network-demo"
            ].forEach(activationStore.deactivate)
        }
        #endif
        #if !DREL_CONTAINER_ONLY && !DREL_V2_MANAGED_ACTIONS_ONLY
        if isUITesting {
            TestDataSeeder.populateIfNeeded()
            // UI 测试要求全新账本：授权持久化（正常功能）会让重装的测试
            // 设备带着旧授权跑——首调静默命中账本而不是弹面板
            // （2026-08-24 定位：测试设备与 `booted` 不是同一台导致卸载无效）。
            if ProcessInfo.processInfo.arguments.contains("--reset-permission-grants") {
                HTMLAppPermissionLedger.shared.revokeAll()
                // RuntimeCenter creates a second ledger instance over the same
                // storage; clearing only the legacy shared singleton left the
                // runtime's grants alive and silently skipped permission UI.
                HTMLAppRuntimeCenter.shared.permissionLedger.revokeAll()
            }
            // UI 测试要求每次都从「未授权」开始：清掉 Drel OAuth 的 refresh token，
            // 让打开 VOT 时重新走 consent → grant（否则上一轮留下的 grant 会静默复用）。
            if ProcessInfo.processInfo.arguments.contains("--uitest-reset-oauth") {
                Task { @MainActor in
                    try? await DrelOAuthBroker().revokeAll(appIDs: [])
                }
            }
        } else {
            DispatchQueue.global(qos: .userInitiated).async {
                TestDataSeeder.populateIfNeeded()
            }
        }
        #endif
    }

    func presentLaunchDemosIfRequested() {
        // The component catalog is a development-only visual test surface. It
        // must not be reachable from the Store binary through launch args.
        #if !DREL_CONTAINER_ONLY
        if ProcessInfo.processInfo.arguments.contains("--show-component-catalog") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                guard let self = self else { return }
                let catalogVC = ComponentCatalogViewController()
                let nav = UINavigationController(rootViewController: catalogVC)
                nav.modalPresentationStyle = .fullScreen
                self.window?.rootViewController?.present(nav, animated: false)
            }
        }
        #endif

        //  Support automated testing via launch arguments
        #if !DREL_CONTAINER_ONLY
        if ProcessInfo.processInfo.arguments.contains("-RunAllTests") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                if let tabBarController = self.window?.rootViewController as? UITabBarController {
                    tabBarController.selectedIndex = 1
                    if let nav = tabBarController.viewControllers?[1] as? UINavigationController,
                       let testVC = nav.viewControllers.first as? ManifestTestCasesViewController {
                        testVC.runAllTests()
                    }
                }
            }
        }
        #endif
    }

    func runLaunchFixturesIfRequested() {
        #if !DREL_CONTAINER_ONLY
        registerNotificationFixtureIfRequested()
        registerBridgePermissionFixtureIfRequested()
        seedDataTemplateInboxFixtureIfRequested()
        seedStoredContentInboxIfRequested()
        showPWAAppCenterIfRequested(); ScreenshotAnnotationDebugLaunch.presentIfRequested()
        if ProcessInfo.processInfo.arguments.contains("--reset-default-startup-app") {
            UserDefaults.standard.removeObject(forKey: SettingsPreferenceKeys.defaultStartupAppID)
        }
        #endif

        #if DEBUG
        // Dev-loop hook: the production launch flow never re-registers an
        // already-activated install; `-ForceRegisterPush` re-runs APNs
        // registration so a local development push sender can pick up the
        // current token (mirrored to the app group by PushNotificationManager).
        if ProcessInfo.processInfo.arguments.contains("-ForceRegisterPush") {
            PushNotificationManager.shared.registerForPushNotifications()
        }
        #endif
    }

    #if !DREL_CONTAINER_ONLY
    private func registerNotificationFixtureIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("--register-pwa-notification-fixture") else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in }
        let fixture = notificationFixture()
        let manifest = HTMLAppManifest(
            appID: fixture.appID,
            name: fixture.name,
            startURL: "\(fixture.origin)\(fixture.route)",
            allowedOrigins: [fixture.origin],
            capabilities: [.notification],
            routes: fixture.routes,
            cache: HTMLAppCachePolicy(
                strategy: .manifest,
                version: "2026.08.10",
                persistent: true,
                restoresLastState: true
            )
        )
        do {
            try HTMLAppRuntimeCenter.shared.trustRegistry.register(manifest)
            StructuredLogger.shared.info("Registered APNs route fixture", category: .navigation)
            openNotificationFixtureIfRequested()
        } catch {
            StructuredLogger.shared.error(
                "Unable to register APNs route fixture: \(error.localizedDescription)",
                category: .navigation
            )
        }
    }

    private func registerBridgePermissionFixtureIfRequested() {
        let fixtureAppID = "com.webbridgekit.fixture.permissions"
        guard ProcessInfo.processInfo.arguments.contains("--register-pwa-permission-fixture") else {
            // UI 测试注册的 fixture 会持久写进信任清单和激活账本；正常启动
            // 时清掉，否则测试宿主（模拟器）的「我的应用」宫格会残留演示应用。
            try? HTMLAppRuntimeCenter.shared.trustRegistry.unregister(appID: fixtureAppID)
            HTMLAppPushActivationStore().deactivate(fixtureAppID)
            return
        }
        let runtime = HTMLAppRuntimeCenter.shared
        let includesV2Actions = ProcessInfo.processInfo.arguments.contains("--pwa-v2-actions")
        let includesOfflineQuery = ProcessInfo.processInfo.arguments.contains("--pwa-offline-query")
        let includesVoiceGame = ProcessInfo.processInfo.arguments.contains("--pwa-voice-jump")
        let includesVoiceDandelion = ProcessInfo.processInfo.arguments.contains("--pwa-voice-dandelion")
        // Register the fixture under the ACTIVE gateway identity when one is
        // configured: the permission center syncs runtime.gatewayIdentity to
        // the active gateway on open, and that sync wipes grants recorded
        // under any other identity (removeGrants on change). Seeding under
        // "test-gateway" made the grant vanish the moment the center opened
        // on a device with a configured gateway. Fall back to the test
        // identity only when no gateway is active.
        let gatewayRegistry = HTMLAppGatewayRegistry(officialGateway: DrelGatewayConfiguration.official)
        if gatewayRegistry.activeGateway() == nil {
            // 全新安装的首次运行：官方网关可能尚未激活，而本会话稍后的
            // 官方网关引导会激活它并切换 gatewayIdentity——那会按上面的
            // 语义清空授权账本。这里先把官方网关激活，保证 fixture 注册、
            // 授权记录与权限中心读取全程使用同一个身份。
            try? gatewayRegistry.save(DrelGatewayConfiguration.official, activate: true)
        }
        let activeGateway = gatewayRegistry.activeGateway()
        let fixtureIdentity = activeGateway
            .map { "\($0.id)#\($0.publicKeyID ?? "unsigned")" }
            ?? "test-gateway"
        runtime.gatewayIdentity = fixtureIdentity
        // 「始终允许」是用户决定，必须活过重启：这里不能无条件清 fixture 授权，
        // 否则每次冷启动都会丢掉上次的持久授权并重新弹面板（2026-10-22 实测）。
        // 只有测试显式要求全新账本时才清（--reset-permission-grants）。
        if ProcessInfo.processInfo.arguments.contains("--reset-permission-grants") {
            runtime.permissionLedger.revokeAll(appID: "com.webbridgekit.fixture.permissions")
        }
        let origin = ProcessInfo.processInfo.environment["WBK_PWA_PERMISSION_ORIGIN"] ?? "http://localhost:8081"
        let route = includesVoiceDandelion ? FixturePaths.localVoiceDandelion : (
            includesVoiceGame ? FixturePaths.localVoiceJump :
            includesV2Actions ? FixturePaths.localPermissionV2Actions : FixturePaths.Local.pwaPermission.indexPath
        )
        let startURL = includesV2Actions
            ? "\(origin)\(route)?revision=20261030-route-lab"
            : "\(origin)\(route)"
        let manifest = HTMLAppManifest(
            appID: "com.webbridgekit.fixture.permissions",
            name: "原生能力演示",
            startURL: startURL,
            allowedOrigins: [origin],
            capabilities: [.bluetooth, .clipboard, .camera, .location, .fileImport, .share],
            capabilitiesV2: includesVoiceGame || includesVoiceDandelion ? [
                HTMLAppActionDeclaration(
                    action: .audioLevel,
                    origins: [origin],
                    purposeId: "fixture-audio-level-demo",
                    purpose: "使用实时音量控制游戏跳跃",
                    scope: .always
                )
            ] : includesV2Actions ? [
                HTMLAppActionDeclaration(
                    action: .clipboard,
                    origins: [origin],
                    purposeId: "fixture-clipboard-demo",
                    purpose: "读取或写入演示内容",
                    scope: .always
                ),
                HTMLAppActionDeclaration(
                    action: .getLocation,
                    origins: [origin],
                    purposeId: "fixture-location-demo",
                    purpose: "获取当前位置完成演示",
                    scope: .always
                ),
                HTMLAppActionDeclaration(
                    action: .addToHomeScreen,
                    origins: [origin],
                    purposeId: "fixture-home-demo",
                    purpose: "把演示应用添加到 Drel 首页",
                    scope: .appSession
                ),
                HTMLAppActionDeclaration(
                    action: .share,
                    origins: [origin],
                    purposeId: "fixture-share-demo",
                    purpose: "分享此演示内容",
                    scope: .appSession
                ),
                HTMLAppActionDeclaration(
                    action: .fullscreen,
                    origins: [origin],
                    purposeId: "fixture-fullscreen-demo",
                    purpose: "沉浸显示此演示内容",
                    scope: .appSession
                )
            ] : [],
            routes: [route],
            cache: includesOfflineQuery
                ? HTMLAppCachePolicy(strategy: .manifest, version: "offline-query-v1", persistent: true,
                    resourceManifestURL: "\(origin)/offline-query-manifest.json",
                    resourceManifestSHA256: String(repeating: "a", count: 64))
                : HTMLAppCachePolicy(strategy: .networkOnly, version: "2026.08.13", persistent: false,
                    restoresLastState: true)
        )
        #if DEBUG
        if includesOfflineQuery { OfflineQueryUITestFixture.install(appID: fixtureAppID) }
        #endif
        // UI fixture registration must also satisfy the user-visible
        // activation ledger. Home filters registered manifests to apps that
        // were actually push-activated, so without this the fixture exists in
        // the trust registry but never renders as a test tile.
        HTMLAppPushActivationStore().activate(manifest.appID)
        try? runtime.register(manifest)
        if ProcessInfo.processInfo.arguments.contains("--seed-pwa-permission-grant") {
            runtime.permissionLedger.grant(
                subject: HTMLAppPermissionSubject(
                    gatewayIdentity: runtime.gatewayIdentity,
                    appID: manifest.appID,
                    origin: origin
                ),
                capability: .clipboard,
                scope: .always,
                actionIdentity: "fixture-clipboard-demo"
            )
        }
    }

    private func openNotificationFixtureIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("--open-pwa-notification-fixture") else { return }
        let fixture = notificationFixture()
        let userInfo: [AnyHashable: Any] = [
            "version": "1",
            "appId": fixture.appID,
            "route": fixture.route,
            "title": fixture.notificationTitle,
            "body": fixture.notificationBody,
            "params": fixture.parameters
        ]
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            PushNotificationManager.shared.handleNotificationTap(
                userInfo: userInfo,
                rootViewController: self?.window?.rootViewController
            )
        }
    }

    private func notificationFixture() -> NotificationFixture {
        NotificationFixture(processInfo: ProcessInfo.processInfo)
    }

    private func seedDataTemplateInboxFixtureIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("--seed-data-template-inbox") else { return }
        Task { @MainActor in
            try? await MessageEngine.shared.receive(MessagePayload(
                id: "ui-data-template",
                title: "数据模板",
                body: "打开数据模板页验证目录形态收藏",
                channel: "official",
                category: "url",
                targetURL: "https://drel.app/test/template/v1/"
            ))
        }
    }

    private struct NotificationFixture {
        let origin: String
        let appID: String
        let name: String
        let route: String
        let routes: [String]
        let parameters: [String: String]
        let notificationTitle: String
        let notificationBody: String

        init(processInfo: ProcessInfo) {
            origin = processInfo.environment["WBK_PWA_FIXTURE_ORIGIN"] ?? "http://localhost:8081"
            let requestedCase = processInfo.environment["WBK_PWA_FIXTURE_CASE"]

            switch requestedCase {
            case "task":
                appID = "com.webbridgekit.fixture.agent-console"
                name = "Agent Console Fixture"
                route = FixturePaths.Local.pwaAgentConsole.indexPath
                routes = [route, FixturePaths.Local.pwaAgentConsole.approvalPath]
                parameters = ["taskId": "run-20260810", "status": "completed"]
                notificationTitle = "运行任务已完成"
                notificationBody = "点击查看任务输出并继续处理"
            case "approval":
                appID = "com.webbridgekit.fixture.agent-console"
                name = "Agent Console Fixture"
                route = FixturePaths.Local.pwaAgentConsole.approvalPath
                routes = [FixturePaths.Local.pwaAgentConsole.indexPath, route]
                parameters = ["requestId": "approval-42", "source": "remote-task"]
                notificationTitle = "需要你的确认"
                notificationBody = "打开审批页面后仍需手动确认"
            default:
                appID = "com.webbridgekit.fixture.chat"
                name = "Chat Fixture"
                route = processInfo.environment["WBK_PWA_FIXTURE_ROUTE"] ?? FixturePaths.Local.pwaNotification.indexPath
                routes = Array(Set([
                    route,
                    FixturePaths.Local.pwaNotification.indexPath,
                    FixturePaths.Local.pwaNotification.approvalPath
                ])).sorted()
                parameters = ["conversationId": "user-42", "messageId": "message-7"]
                notificationTitle = "收到一条新消息"
                notificationBody = "点击回到与 User 42 的对话"
            }
        }
    }

    private func showPWAAppCenterIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("--show-pwa-app-center") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let tabBarController = self?.window?.rootViewController as? TabBarController else { return }
            tabBarController.selectedIndex = 0
            guard let navigationController = tabBarController.selectedViewController as? UINavigationController else { return }
            navigationController.pushViewController(PWAAppCenterViewController(), animated: false)
        }
    }
    #endif
}

// MARK: - Self-hosted push UI-test loopback fixture

#if DEBUG
private enum DrelSelfHostedUITestFixture {
    private static let port: NWEndpoint.Port = 18081
    private static var listener: NWListener?
    private static let queue = DispatchQueue(label: "app.drel.ui-test-fixture")

    static func startIfRequested() {
        guard ProcessInfo.processInfo.isWebBridgeKitUITesting,
              ProcessInfo.processInfo.environment["WBK_SELF_HOSTED_UI_TEST_FIXTURE"] == "1",
              listener == nil
        else { return }

        do {
            // The listener must also come up on a second launch soon after the
            // first: this side closes every connection it answers, so the
            // previous launch's sockets sit in TIME_WAIT on this port for half
            // a minute, and a plain bind refuses the port meanwhile.
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            let listener = try NWListener(using: parameters, on: port)
            listener.stateUpdateHandler = { state in
                if case .failed(let error) = state {
                    print("[UITestFixture] self-hosted loopback listener failed: \(error)")
                }
            }
            listener.newConnectionHandler = { connection in
                accept(connection)
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            // The UI test will surface a failed connection. Never expose this
            // internal fixture or its error details in a production UI.
            self.listener = nil
        }
    }

    private static func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveRequest(on: connection, data: Data())
    }

    private static func receiveRequest(on connection: NWConnection, data: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { chunk, _, complete, _ in
            var collected = data
            if let chunk { collected.append(chunk) }
            if let end = collected.range(of: Data("\r\n\r\n".utf8)) {
                respond(to: connection, requestHead: collected[..<end.lowerBound])
            } else if complete || collected.count >= 16_384 {
                connection.cancel()
            } else {
                receiveRequest(on: connection, data: collected)
            }
        }
    }

    private static func respond(to connection: NWConnection, requestHead: Data.SubSequence) {
        let firstLine = String(decoding: requestHead, as: UTF8.self)
            .split(separator: "\n", maxSplits: 1).first ?? ""
        let parts = firstLine.split(separator: " ", maxSplits: 2)
        let method = parts.first.map(String.init) ?? ""
        let path = parts.dropFirst().first.map(String.init) ?? ""

        let body: String
        let status: String
        switch (method, path) {
        case ("GET", "/.well-known/drel-push.json"):
            status = "200 OK"
            body = """
            {"schema":"drel.self-hosted-push.v1","name":"Simulator Self-hosted","publicBaseURL":"http://127.0.0.1:18081","registrationPath":"/self-hosted/register","pairingPath":"/self-hosted/pairings","healthPath":"/health","unregisterPath":"/unregister"}
            """
        case ("GET", "/health"):
            status = "200 OK"
            body = "{\"status\":\"ok\",\"apnsReady\":true}"
        case ("POST", "/self-hosted/pairings"):
            status = "200 OK"
            body = "{\"pairingToken\":\"ui-test-ticket\"}"
        case ("POST", "/self-hosted/register"):
            status = "201 Created"
            body = "{\"ok\":true}"
        case ("GET", "/.well-known/drel-managed-push.json"):
            status = "200 OK"
            body = """
            {"schema":"drel.managed-encrypted-push.v1","name":"Simulator Managed Encrypted Push","publicBaseURL":"http://127.0.0.1:18081","registrationPath":"/managed-push/register","pairingPath":"/managed-push/pairings","recipientPath":"/managed-push/recipients/{deviceKey}","deliveryPath":"/managed-push/deliveries/{deviceKey}","unregisterPath":"/managed-push/unregister","healthPath":"/managed-push/health","envelopeSchema":"drel.push-envelope.v1"}
            """
        case ("GET", "/managed-push/health"):
            status = "200 OK"
            body = "{\"status\":\"ok\",\"apnsReady\":true}"
        case ("POST", "/managed-push/pairings"):
            status = "200 OK"
            body = "{\"schema\":\"drel.managed-encrypted-push-pairing.v1\",\"pairingToken\":\"managed-ui-test-ticket\",\"expiresAt\":\"2999-01-01T00:00:00Z\",\"configurationURL\":\"drel://managed-encrypted-push?server=http%3A%2F%2F127.0.0.1%3A18081&token=managed-ui-test-ticket\"}"
        case ("POST", "/managed-push/register"):
            status = "201 Created"
            body = "{\"schema\":\"drel.managed-encrypted-push-registration.v1\",\"deviceKey\":\"simulator-managed-key\",\"recipientPath\":\"/managed-push/recipients/simulator-managed-key\","
                + "\"deliveryPath\":\"/managed-push/deliveries/simulator-managed-key\",\"message\":\"Managed encrypted push is ready\"}"
        default:
            status = "404 Not Found"
            body = "{\"code\":404}"
        }

        let response = "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
#endif
