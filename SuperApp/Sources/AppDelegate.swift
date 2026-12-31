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

extension ProcessInfo {
    var isWebBridgeKitUITesting: Bool {
        let supportedArguments = ["-UITesting", "--UITesting", "--ui-testing"]
        return supportedArguments.contains { arguments.contains($0) }
    }
}

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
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
        configureHostPolicy()

        let start = Date()

        CrashLogManager.shared.initialize()
        DrelSessionExitSentinel.shared.checkPreviousSession()
        NetworkMonitor.shared.startMonitoring()
        Self.configureRuntimePresenters()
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
        Self.prepareLaunchData(isUITesting: isUITesting)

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
            await MessageEngine.shared.setStore(messageStore, channelAliases: DrelGatewayConfiguration.messageChannelAliases)
        }

        restoreLaunchDestination(launchOptions, isUITesting: isUITesting)

        // 注册推送通知
        UNUserNotificationCenter.current().delegate = self
        Self.registerNotificationActions()
        presentLaunchDemosIfRequested()

        if !isUITesting {
            DispatchQueue.global(qos: .utility).async {
                PushRelayManager.shared.connect()
            }
        }

        // Message avatars (push `icon`) cache on disk for 30 days: the inbox
        // and detail screens must render them offline and never re-download
        // per visit (plain URLSession fetched fresh every time).
        ImageCache.default.diskStorage.config.expiration = .days(30)

        // Stored push content (ADR-0008) is kept until its message is
        // deleted; the store is bounded on its own.
        #if !DREL_CONTAINER_ONLY
        DrelStoredContent.followMessages()
        #endif

        let duration = Date().timeIntervalSince(start)
        Log.info("App launch took \(String(format: "%.3f", duration))s", category: .performance)

        runLaunchFixturesIfRequested()
        return true
    }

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

    private func configureHostPolicy() {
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
    }

    private func restoreLaunchDestination(_ launchOptions: [UIApplication.LaunchOptionsKey: Any]?, isUITesting: Bool) {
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
    }
}
