//
//  AppDelegate.swift
//  SuperApp
//
//  Created on 2026-01-16.
//

import UIKit
import UserNotifications
import SwiftUI
import WebBridgeKit
import Kingfisher
#if DEBUG
import Network
#endif

extension ProcessInfo {
    var isWebBridgeKitUITesting: Bool {
        let supportedArguments = ["-UITesting", "--UITesting", "--ui-testing"]
        return supportedArguments.contains { arguments.contains($0) }
    }
}

@main
class AppDelegate: UIResponder, UIApplicationDelegate, UNUserNotificationCenterDelegate {

    private static let copyNotificationCategoryIdentifier = "DREL_COPY"
    private static let copyNotificationActionIdentifier = "DREL_COPY_ACTION"

    var window: UIWindow?

    /// A `drel://` URL that launched the app cold; processed once the window
    /// exists (see application(_:didFinishLaunchingWithOptions:)).
    private var pendingExternalLaunchURL: URL?
    private var sceneHasExplicitLaunchDestination = false

    var hasExplicitLaunchDestination: Bool {
        pendingExternalLaunchURL != nil || sceneHasExplicitLaunchDestination
    }

    func markSceneLaunchDestination(_ isExplicit: Bool) {
        sceneHasExplicitLaunchDestination = isExplicit
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(
            name: "Default Configuration",
            sessionRole: connectingSceneSession.role
        )
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }

    func adoptSceneWindow(_ window: UIWindow, hasExplicitLaunchDestination: Bool) {
        // Keep existing app-level routing code pointed at the scene-owned window.
        self.window = window
        sceneHasExplicitLaunchDestination = hasExplicitLaunchDestination
        Task {
            await EngineBootstrap.shared.initialize(in: window)
        }
    }

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        #if DEBUG && DREL_ISOLATED_PREVIEW_TEST
        // This bundle is only a test harness. Do not initialize production
        // gateways, push, OAuth, shared storage, or other native capabilities.
        return true
        #endif
        // Offline stale-package fallback hooks for every WebJavaScriptBridge
        // created through the framework's convenience initializer. The
        // verifier carries the official gateway public key; the offline
        // provider only reports a CONFIRMED offline condition, never the
        // unknown cold-start state.
        HTMLAppOfflineFallbackRuntime.signatureVerifier = DrelHTMLAppLaunchSupport.signatureVerifier
        HTMLAppOfflineFallbackRuntime.isOfflineProvider = { DrelHTMLAppLaunchSupport.isConfirmedOffline }
#if DEBUG
        DrelOfflineE2EFixture.bootstrapIfNeeded()
#endif

#if !DREL_ISOLATED_PREVIEW_TEST
        PushCipher.configure(
            appGroup: "group.com.webbridgekit.superapp",
            keychainService: "com.webbridgekit.superapp.push-crypto"
        )
        SelfHostedPushCrypto.configure(appGroup: "group.com.webbridgekit.superapp")
        DrelCaptureEditorPresenter.installAsCaptureEditor()
#endif
        #if DREL_CONTAINER_ONLY && !DREL_V2_MANAGED_ACTIONS_ONLY
        WebBridgeHostCapabilityPolicy.containerOnlyOverride = true
        WebBridgeHostCapabilityPolicy.nativeActionAllowlist = nil
        WebBrowserManager.shared.webGrantsPresenter = nil
        #elseif DREL_V2_MANAGED_ACTIONS_ONLY
        WebBridgeHostCapabilityPolicy.containerOnlyOverride = false
        WebBridgeHostCapabilityPolicy.nativeActionAllowlist = [
            "haptic", "vibrate", "share", "fullscreen",
            "clipboard", "getLocation", "addToHomeScreen", "sensors", "getCapabilities"
        ]
        #if DREL_151_MICROPHONE || DREL_152_MICROPHONE
        WebBridgeHostCapabilityPolicy.nativeActionAllowlist?.insert("audioLevel")
        // Release-verification probe (grepped by the archive gate); inert without the launch argument.
        if ProcessInfo.processInfo.arguments.contains("--wbk-audio-allowlist-probe") { NSLog("drel.action.audioLevel.allowlisted") }
        #endif
        #if DREL_158_MEDIA_PICK
        WebBridgeHostCapabilityPolicy.nativeActionAllowlist?.formUnion(["pickImage", "pickVideo"])
        if ProcessInfo.processInfo.arguments.contains("--wbk-media-allowlist-probe") { NSLog("drel.action.pickImage.allowlisted"); NSLog("drel.action.pickVideo.allowlisted") }
        #endif
        #if DREL_159_SCREEN_CAPTURE
        WebBridgeHostCapabilityPolicy.nativeActionAllowlist?.insert("captureScreenshot")
        #endif
        DrelBluetoothAction.allowlistIfEnabled()
        WebBrowserManager.shared.webGrantsPresenter = nil
        #else
        WebBridgeHostCapabilityPolicy.containerOnlyOverride = false
        WebBridgeHostCapabilityPolicy.nativeActionAllowlist = nil
        WebBrowserManager.shared.webGrantsPresenter = { hostVC in
            // 沉浸式浏览器隐藏了导航栏，推入的授权页需要显式恢复，
            // 否则网页授权管理页没有返回入口。
            hostVC.navigationController?.setNavigationBarHidden(false, animated: false)
            let vc = UIHostingController(rootView: WebOriginGrantsView())
            vc.title = "网页授权管理"
            vc.hidesBottomBarWhenPushed = true
            hostVC.navigationController?.pushViewController(vc, animated: true)
        }
        #endif

        let start = Date()

        CrashLogManager.shared.initialize()
        DrelSessionExitSentinel.shared.checkPreviousSession()
        NetworkMonitor.shared.startMonitoring()
        HTMLAppHostUI.settingsViewControllerProvider = SuperAppHTMLAppSettingsProvider.shared
        DrelOfflineDiagnostics.presentationProvider = { hostViewController, appID in
            hostViewController.navigationController?.setNavigationBarHidden(false, animated: false)
            let diagnosticsController = UIHostingController(
                rootView: OfflineAppHealthView()
            )
            diagnosticsController.title = "离线应用诊断 · \(appID)"
            diagnosticsController.hidesBottomBarWhenPushed = true
            hostViewController.navigationController?.pushViewController(
                diagnosticsController,
                animated: true
            )
        }
        Self.configureHomeScreenPresenter()
        Self.configurePermissionCenterOpener()
        Self.syncRuntimeGatewayIdentity()
        Self.cleanupDeadSeedFavorites()
        Self.cleanupSeededManifestCache()

        if let serverURL = ServerConfigManager.shared.getActiveBaseURL() {
            CrashLogManager.shared.serverBaseURL = serverURL
            CrashLogManager.shared.uploadPendingCrashReports()
        }

        let isUITesting = ProcessInfo.processInfo.isWebBridgeKitUITesting
        WebBrowserManager.clearLastSessionIfRequested()
        if isUITesting,
           ProcessInfo.processInfo.arguments.contains("--reset-self-hosted-push") {
            SelfHostedPushConfiguration.remove()
            SelfHostedPushCrypto.discardIdentity()
        }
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
            Self.cleanupInvalidHistoryURLs()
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
                Self.cleanupInvalidHistoryURLs()
            }
        }
        #else
        Self.cleanupInvalidHistoryURLs()
        #endif

        // APNs sandbox tokens rotate across reinstalls; refresh silently on
        // every launch so the server always holds the current one.
        if !isUITesting {
            // Mirror bundled ringtones into Library/Sounds so named push
            // sounds resolve even if bundle-root lookup misbehaves on device.
            DispatchQueue.global(qos: .utility).async {
                PushSoundInstaller.install()
            }
            DispatchQueue.main.async {
                Self.refreshPushRegistration()
            }
        }

        // Removed startup clearAll() — it was deleting PersistentCache files that should survive app restarts.
        // Cache cleanup is now handled by WebCacheManager.scheduleAutoCleanup() which respects persistence.

        // 初始化 WebBridgeKit（异步执行，避免偶尔阻塞主线程导致卡 loading）
        // UI 测试时禁用 WebBridgeKit 预热，减少主线程压力和 WebKit 进程消耗
        if !isUITesting {
            DispatchQueue.global(qos: .userInitiated).async {
                WebBridgeKitManager.shared.initialize()
            }
        } else {
            WebBridgeLogger.shared.info("WebBridgeKit initialized (warmup skipped for UI testing)")
        }

        let messageStore = UserDefaultsMessageStore(key: "SuperCache_Messages")
        Task {
            await MessageEngine.shared.setStore(messageStore)
        }

        #if !DREL_CONTAINER_ONLY
        // UI-test reset must run before the root tab bar loads: the tab bar
        // reads the default startup app in viewDidLoad/viewDidAppear and would
        // open the stale immersive container before the flag clears below.
        if ProcessInfo.processInfo.arguments.contains("--reset-default-startup-app") {
            UserDefaults.standard.removeObject(forKey: SettingsPreferenceKeys.defaultStartupAppID)
        }
        #endif

        // 会话恢复：iOS 在系统设置修改隐私权限（TCC）会终止 App——
        // 「前往系统设置」引导流程回来必然是冷启动。5 分钟内的上次
        // 浏览页自动重开，用户改完权限回来直接续上原页面重试。
        // UI 测试默认关闭（UserDefaults 跨用例残留会让后续用例误恢复），
        // 由本行为专门的测试用 --enable-session-restore 显式打开。
        let defaultStartupAppID = UserDefaults.standard
            .string(forKey: SettingsPreferenceKeys.defaultStartupAppID) ?? ""
        // drel://app cold launch is an explicit destination: capture it before
        // the restore decision (it suppresses session restore) and run once
        // the window exists. A notification cold launch outranks it.
        if let coldURL = launchOptions?[.url] as? URL,
           coldURL.scheme?.lowercased() == "drel",
           launchOptions?[.remoteNotification] == nil {
            pendingExternalLaunchURL = coldURL
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self, let url = self.pendingExternalLaunchURL else { return }
                self.pendingExternalLaunchURL = nil
                _ = self.handleDrelExternalURL(url)
            }
        }
        let restoreEnabled = DrelStartupNavigationPolicy.shouldRestoreRecentSession(
            isUITesting: isUITesting,
            explicitlyEnablesUITestRestore: ProcessInfo.processInfo.arguments
                .contains("--enable-session-restore"),
            // A notification response supplies the user's explicit destination.
            launchedFromRemoteNotification: launchOptions?[.remoteNotification] != nil,
            // A trusted default app is opened by TabBarController. Letting the
            // delayed recent-session restore run as well creates a second
            // normal browser and strips the immersive presentation.
            hasDefaultStartupApp: !defaultStartupAppID.isEmpty
        )
        // The external link (pending above) already claims this launch.
        if restoreEnabled, pendingExternalLaunchURL == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self = self, !self.sceneHasExplicitLaunchDestination,
                      WebBrowserManager.shared.getCurrentBrowser() == nil,
                      self.window?.rootViewController != nil,
                      let url = WebBrowserManager.restorableLastURL() else { return }
                // A trusted HTML app (e.g. VOT) must reopen as the app, not as a plain
                // browser tab: only the app path installs the Drel OAuth bridge, so a
                // tab restore would leave the user on "Command not allowed".
                if let root = self.window?.rootViewController,
                   DrelHTMLAppLaunchSupport.restoreHTMLAppIfNeeded(url: url, from: root) {
                    return
                }
                WebBrowserManager.shared.openBrowser(
                    url: url,
                    params: WebBrowserParams(useManifestLoader: false)
                )
            }
        }

        // 注册推送通知
        UNUserNotificationCenter.current().delegate = self
        Self.registerNotificationActions()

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

        if !isUITesting {
            DispatchQueue.global(qos: .utility).async {
                PushRelayManager.shared.connect()
            }
        }

        // Message avatars (push `icon`) cache on disk for 30 days: the inbox
        // and detail screens must render them offline and never re-download
        // per visit (plain URLSession fetched fresh every time).
        ImageCache.default.diskStorage.config.expiration = .days(30)

        let duration = Date().timeIntervalSince(start)
        Log.info("App launch took \(String(format: "%.3f", duration))s", category: .performance)

        #if !DREL_CONTAINER_ONLY
        registerNotificationFixtureIfRequested()
        registerBridgePermissionFixtureIfRequested()
        seedDataTemplateInboxFixtureIfRequested()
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

        return true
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

    func applicationWillEnterForeground(_ application: UIApplication) {
        Log.info("App entering foreground", category: .general)
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        DrelSessionExitSentinel.shared.markBackground()
        Log.info("App entering background", category: .general)
    }

    func applicationWillTerminate(_ application: UIApplication) {
        DrelSessionExitSentinel.shared.markBackground()
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        DrelSessionExitSentinel.shared.markActive()
        // Import push payloads recorded by the Notification Service Extension
        // while the app was backgrounded or killed (Bark-style recovery).
        Task {
            await PendingMessageImporter.importPending()
        }
        #if !DREL_CONTAINER_ONLY
        if !ProcessInfo.processInfo.isWebBridgeKitUITesting {
            // Clipboard reads must stay off the activation transition: reading
            // UIPasteboard.string can trigger a slow HTML→text coercion in the
            // pasteboard daemon (synchronous XPC). On the main thread during
            // didBecomeActive that froze the app permanently (watchdog kill,
            // see SuperApp-2026-08-20 hang reports). Defer past the scene
            // transition and read on a background queue instead.
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self else { return }
                TokenManager.shared.parseTokenFromClipboard()
                CommandHandler.shared.checkClipboardOnForeground()
            }
        }
        #endif
    }

    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        // `drel://` is Drel's single intentional external surface: launching a
        // REGISTERED HTML app (DrelExternalAppLink — never a raw web URL) and
        // routing deployment QR codes into the self-hosted import flow.
        if url.scheme?.lowercased() == "drel" {
            return handleDrelExternalURL(url)
        }

        // Drel 1.0 intentionally has no other external command/deep-link surface.
        // Its only web entry is the validated route received from an APNs
        // notification or a trusted gateway manifest. Keeping the legacy
        // WebBridgeKit scheme out of this Store build prevents arbitrary URLs
        // or command payloads from turning it into a generic browser.
        #if DREL_CONTAINER_ONLY
        return false
        #else
        if url.scheme == "webbridgekit" {
            // 解析真实的 URL
            // 假设格式为 webbridgekit://open?url=https%3A%2F%2Fgoogle.com
            if url.host == "open" {
                if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                   let queryItems = components.queryItems,
                   let targetURLString = queryItems.first(where: { $0.name == "url" })?.value,
                   let targetURL = URL(string: targetURLString) {

                    WebBrowserManager.shared.openBrowser(url: targetURL)
                    return true
                }
            } else if url.host == "tab" {
                // 切换 Tab
                if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                   let queryItems = components.queryItems,
                   let indexString = queryItems.first(where: { $0.name == "index" })?.value,
                   let index = Int(indexString),
                   let tabBarController = window?.rootViewController as? UITabBarController {

                    tabBarController.selectedIndex = index
                    return true
                }
            } else if url.host == "command" {
                // Handle webbridgekit://command/<token> — resolve token from server
                let tokenString = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                guard !tokenString.isEmpty else { return false }
                UIPasteboard.general.string = "webbridgekit://command/\(tokenString)"
                Task { @MainActor in
                    CommandHandler.shared.checkClipboardOnForeground()
                }
                return true
            } else if url.host == "runalltests" {
                #if !DREL_CONTAINER_ONLY
                if let tabBarController = window?.rootViewController as? UITabBarController,
                   let nav = tabBarController.viewControllers?[1] as? UINavigationController,
                   let testVC = nav.viewControllers.first as? ManifestTestCasesViewController {
                    tabBarController.selectedIndex = 1
                    // Use performSelector to avoid direct dependency if needed, but here it's fine
                    testVC.runAllTests()
                    return true
                }
                #endif
            }
        }

        return false
        #endif
    }

    // MARK: - drel:// external app link

    /// `drel://app?app_id=…&route=…&param_<name>=…` opens a gateway-signed
    /// registered HTML app — the app equivalent of a push launch. The separate
    /// `drel://open?url=https://…` form opens an ordinary HTTPS page in Drel's
    /// browser without granting registered-app bridge privileges.
    func handleDrelExternalURL(_ url: URL) -> Bool {
        markSceneLaunchDestination(true)
        if DrelExternalAppLink.parse(url) != nil {
            openExternalAppLinkFromHandoff(url)
            return true
        }

        switch url.host?.lowercased() {
        case "open":
            guard let targetURL = externalHTTPSURL(from: url) else {
                presentExternalURLAlert(
                    title: "链接无效",
                    message: "桌面入口只接受有效的 HTTPS 网页地址。"
                )
                return true
            }
            DrelFavoriteOpenPolicy.open(targetURL, from: window?.rootViewController)
            return true
        case "self-hosted-push", "managed-encrypted-push":
            // A deployment QR opened outside the in-app scanner. Keep the
            // payload on the clipboard and guide to the import UI instead of
            // silently auto-pairing from an opaque system handoff.
            UIPasteboard.general.string = url.absoluteString
            HUDService.shared.showSuccess(withStatus: "自托管配置码已复制，请在 设置 → 推送通道 粘贴导入")
            return true
        default:
            return false
        }
    }

    private func externalHTTPSURL(from url: URL) -> URL? {
        guard url.scheme?.lowercased() == "drel",
              url.host?.lowercased() == "open",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let values = components.queryItems?.filter({ $0.name == "url" }),
              values.count == 1,
              let rawValue = values.first?.value,
              rawValue.utf8.count <= 4096,
              let targetURL = URL(string: rawValue),
              targetURL.scheme?.lowercased() == "https",
              let host = targetURL.host, !host.isEmpty,
              targetURL.user == nil, targetURL.password == nil else {
            return nil
        }
        return targetURL
    }

    private func presentExternalURLAlert(title: String, message: String) {
        DispatchQueue.main.async { [weak self] in
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "好", style: .default))
            self?.window?.rootViewController?.present(alert, animated: true)
        }
    }

    private func openExternalAppLinkFromHandoff(_ url: URL) {
        guard let link = DrelExternalAppLink.parse(url) else { return }
        DrelExternalAppLinkOpener.open(link, from: window?.rootViewController)
    }

    // MARK: - Push Notifications

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let tokenParts = deviceToken.map { data in String(format: "%02.2hhx", data) }
        _ = tokenParts.joined()
        PushNotificationManager.shared.didRegisterForRemoteNotifications(withDeviceToken: deviceToken)

        // 将 Token 发送给服务器
        // APIKeyManager.shared.updateDeviceToken(token)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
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
                content: request.content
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
                content: content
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
                let messageChannel = (userInfo["drelSourceChannel"] as? String)
                    ?? (userInfo["channel"] as? String)
                    ?? "apns"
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

    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        let isDelete = (userInfo["delete"] as? Bool) == true
            || (userInfo["delete"] as? String) == "1"
            || (userInfo["delete"] as? NSNumber)?.boolValue == true
        guard isDelete,
              let replacementID = userInfo["id"] as? String,
              !replacementID.isEmpty else {
            completionHandler(.noData)
            return
        }

        // APNs request identifiers are not guaranteed to equal collapse IDs.
        // Match the explicit Bark-compatible `id` carried in userInfo instead.
        UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
            let identifiers = notifications.compactMap { notification -> String? in
                let value = notification.request.content.userInfo["id"] as? String
                return value == replacementID ? notification.request.identifier : nil
            }
            if !identifiers.isEmpty {
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
            }
        }

        let payload = NotificationPayloadMapper.makePayload(
            identifier: replacementID,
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

    private static func registerNotificationActions() {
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

    private func makeMessagePayload(
        identifier: String,
        userInfo: [AnyHashable: Any],
        content: UNNotificationContent
    ) -> MessagePayload {
        NotificationPayloadMapper.makePayload(
            identifier: identifier,
            userInfo: userInfo,
            fallbacks: NotificationPayloadMapper.ContentFallbacks(
                title: content.title,
                body: content.body,
                subtitle: content.subtitle,
                badge: content.badge?.intValue
            )
        )
    }

    // MARK: - DEBUG Helpers

    /// 注入测试URL到历史记录（仅DEBUG模式）
    private func injectTestURLsForDebugging() {
    }

    /// Re-registers an already-authorized installation on launch. iOS rotates
    /// APNs tokens across reinstalls, but a cold launch must never cause the
    /// notification permission sheet to appear before the developer has seen
    /// their local push address and chosen “启用通知”.
    private static func refreshPushRegistration() {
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

    /// 一次性清理：legacy 测试种子收藏指向已下线的 legacy static fixture site
    /// （9-15 容器重建后恒 502），用户设备残留的这批条目永远打不开。
    /// 按 host 精确匹配删除，其余收藏一概不动（用户手动收藏的不受影响）。
    private static func cleanupDeadSeedFavorites() {
        let key = "AppDelegate_DidCleanupDeadSeedHost_v1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }

        Task { @MainActor in
            let favoriteManager = URLFavoriteManager.shared
            let allFavorites = (try? await favoriteManager.getAllFavorites()) ?? []
            var removed = 0
            for fav in allFavorites {
                guard let url = URL(string: fav.url),
                      url.host?.lowercased() == "assets.example.invalid" else { continue }
                try? await favoriteManager.deleteFavorite(url: url)
                removed += 1
            }
            WebBridgeLogger.shared.info("Dead seed favorites cleanup: removed \(removed) entries")
            UserDefaults.standard.set(true, forKey: key)
        }
    }

    /// 清掉开发期播种的 Manifest 缓存条目。
    ///
    /// Manifest 缓存是 `Library/Caches/ManifestCache/` 下的普通 plist，不是
    /// Realm：App 升级时它不会被迁移或清空。曾经装过开发版（Debug 构建会
    /// 播种八个假应用）的用户，升级到商店版后仍会在缓存里看到"俄罗斯方块"
    /// "优购商城"这些条目，而且它们的资源 URL 早已 404，点进去是空白页。
    ///
    /// 只清一次：标记写进 UserDefaults，后续启动不再重复扫描。
    private static func cleanupSeededManifestCache() {
        let key = "AppDelegate_DidPurgeSeededManifestCache_v1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }

        // Synchronous on purpose: the manifest cache is a few kilobytes, and a
        // background hop can be cut short when the app is backgrounded right
        // after launch, which would leave the seeded entries on disk.
        let removed = ManifestStore.shared.purgeSeededFixtures()
        WebBridgeLogger.shared.info(
            "Seeded manifest cleanup finished: removed \(removed.count) entries"
        )
        UserDefaults.standard.set(true, forKey: key)
    }

    private static func cleanupInvalidHistoryURLs() {
        let key = "AppDelegate_DidCleanupAllData_v2"
        guard !UserDefaults.standard.bool(forKey: key) else { return }

        Task { @MainActor in
            let favoriteManager = URLFavoriteManager.shared
            let allFavorites = (try? await favoriteManager.getAllFavorites()) ?? []
            for fav in allFavorites {
                if let url = URL(string: fav.url) {
                    try? await favoriteManager.deleteFavorite(url: url)
                }
            }

            let historyManager = WebPageHistoryManager.shared
            try? await historyManager.clearAllHistory()

            // 预置推荐只在测试环境（Debug）出现；发布构建新装用户的收藏夹
            // 必须从空开始，不得自动塞入任何预置条目。
            #if DEBUG
            let recommended = PresetURLCatalog.recommendedItems
            var seeded = 0
            for item in recommended {
                guard let url = URL(string: item.url) else { continue }
                if (try? await favoriteManager.findFavorite(url: url)) == nil {
                    _ = try? await favoriteManager.addFavorite(url: url, title: item.title)
                    seeded += 1
                }
            }
            WebBridgeLogger.shared.info("Data reset: cleared \(allFavorites.count) favs, seeded \(seeded) recommended")
            #endif

            UserDefaults.standard.set(true, forKey: key)
        }
    }

    /// 授权面板快捷入口：从面板跳到该应用的权限与能力页。全屏推入，
    /// 不落 tab 栏（与权限页验收要求一致）。
    private static func configurePermissionCenterOpener() {
        HTMLAppPermissionPromptPresenter.permissionCenterOpener = { appID in
            DispatchQueue.main.async {
                guard let presenter = topMostViewController() else { return }
                let center = PWAPermissionCenterViewController(appID: appID)
                center.hidesBottomBarWhenPushed = true
                if let nav = presenter.navigationController {
                    nav.pushViewController(center, animated: true)
                } else {
                    let nav = UINavigationController(rootViewController: center)
                    nav.modalPresentationStyle = .fullScreen
                    presenter.present(nav, animated: true)
                }
            }
        }
    }

    /// 启动时把已激活网关身份同步给运行时。
    ///
    /// 此前 gatewayIdentity 只在打开应用中心/权限中心时才被赋值，导致商店构建
    /// 冷启动后它仍是空字符串；此时 Bridge 调用受保护能力会在
    /// `permissionSubject` 处判为「未配置可信网关」直接拒绝 —— 授权根本没机会
    /// 落账，表现为「始终允许」活不过杀掉重开（2026-10-22 用户实测）。
    private static func syncRuntimeGatewayIdentity() {
        let runtime = HTMLAppRuntimeCenter.shared
        let registry = HTMLAppGatewayRegistry(officialGateway: DrelGatewayConfiguration.official)
        if let active = registry.activeGateway() {
            runtime.gatewayIdentity = "\(active.id)#\(active.publicKeyID ?? "unsigned")"
        }
    }

    /// Wires the SDK's trusted add-to-home action to Drel's own app catalog.
    /// JavaScript cannot choose an arbitrary URL; the provider re-resolves the
    /// document back to the registered manifest whose own start directory (or
    /// a declared route) contains it, never a same-origin sibling such as the
    /// SDK Lab page; the activation store filters what appears on the grid.
    private static func configureHomeScreenPresenter() {
        let runtime = HTMLAppRuntimeCenter.shared
        WebBridgeHostCapabilityPolicy.homeScreenContextProvider = { documentURL, origin in
            guard let manifest = DrelHomeScreenScope.owner(
                of: documentURL, origin: origin,
                manifests: runtime.trustRegistry.registeredManifests(),
                isHostOwnedDocument: SDKLabBridgeHost.LabSite.isLabURL
            ) else { return nil }
            return HTMLAppHomeScreenTarget(
                manifest: manifest,
                documentURL: documentURL,
                origin: origin
            )
        }

        let activationStore = HTMLAppPushActivationStore()
        let metadataStore = HTMLAppPresentationMetadataStore()
        WebBridgeHostCapabilityPolicy.homeScreenPresenter = { target in
            if activationStore.contains(target.manifest.appID) {
                return .alreadyPresent
            }
            if target.manifest.webManifest != nil {
                let resolved = try await HTMLAppWebManifestAdapter().load(forTrustedParent: target.manifest)
                try metadataStore.set(resolved, for: target.manifest.appID)
            }
            activationStore.activate(target.manifest.appID)
            NotificationCenter.default.post(name: .htmlAppHomeScreenDidChange, object: target.manifest.appID)
            return .added
        }
        // 网页 `addToHomeScreen {placement:"phoneHomeScreen"}` 动作弹出
        // iPhone 主屏幕添加引导；从最顶层 VC 呈现，浏览器/应用中心同源。
        WebBridgeHostCapabilityPolicy.phoneHomeScreenGuidePresenter = { target in
            DispatchQueue.main.async {
                guard let presenter = Self.topMostViewController() else { return }
                PhoneHomeScreenGuidePresenter.present(from: presenter, manifest: target.manifest)
            }
        }
    }

    /// 全局 SDK 钩子弹窗用的最顶层 VC：跨 key window 沿 presented 链下探。
    private static func topMostViewController() -> UIViewController? {
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap({ $0.windows })
            .first(where: { $0.isKeyWindow }),
              let root = window.rootViewController else { return nil }
        var top = root
        while let presented = top.presentedViewController { top = presented }
        return top
    }
}

// MARK: - DebugWindow
// DebugWindow（摇一摇调试面板，DEBUG 专属，Release 回退 UIWindow）已迁至
// SuperApp/Sources/Utilities/DebugWindow.swift。

// MARK: - Self-hosted push UI-test loopback fixture

// This lives in AppDelegate.swift so the existing Xcode project compiles it
// without regenerating project files. It is absent from Drel's Store build.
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
            let listener = try NWListener(using: .tcp, on: port)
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
            body = "{\"schema\":\"drel.managed-encrypted-push-registration.v1\",\"deviceKey\":\"simulator-managed-key\",\"recipientPath\":\"/managed-push/recipients/simulator-managed-key\",\"deliveryPath\":\"/managed-push/deliveries/simulator-managed-key\",\"message\":\"Managed encrypted push is ready\"}"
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
