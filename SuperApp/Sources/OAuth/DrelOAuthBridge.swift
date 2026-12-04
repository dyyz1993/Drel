import Foundation
import UIKit
import WebKit
import WebBridgeKit

public final class DrelOAuthBridgeHandler: NSObject, WKScriptMessageHandler {
    public static let messageHandlerName = "DrelOAuthBridge"
    private let broker: DrelOAuthBroker

    public init(broker: DrelOAuthBroker) {
        self.broker = broker
    }

    public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let action = body["action"] as? String,
              let callbackID = (body["callbackId"] as? String) ?? (body["messageId"] as? String),
              ["authorization.request", "authorization.getStatus", "authorization.fetch", "authorization.revoke"].contains(action) else {
            return
        }
        NSLog("[OAuthBridge] action=%@ params=%@", action, body)
        let parameters = body["params"] as? [String: Any] ?? body
        Task { @MainActor in
            await self.handle(action: action, parameters: parameters, callbackID: callbackID, webView: message.webView)
        }
    }

    @MainActor
    private func handle(action: String, parameters: [String: Any], callbackID: String, webView: WKWebView?) async {
        let identity = self.identity(from: webView)
        do {
            let result: [String: Any]
            switch action {
            case "authorization.request":
                let scopes = parameters["scopes"] as? [String] ?? []
                let status = try await broker.authorizationRequest(
                    scopes: scopes,
                    gatewayIdentity: identity.gateway,
                    appID: identity.appID,
                    documentOrigin: identity.origin,
                    pairingRequestID: (parameters["pairingRequestId"] as? String)
                        ?? identity.parameters["pairing_request_id"]
                )
                result = try dictionary(from: status)
            case "authorization.getStatus":
                let status = try broker.status(
                    gatewayIdentity: identity.gateway,
                    appID: identity.appID,
                    documentOrigin: identity.origin
                )
                result = try dictionary(from: status)
            case "authorization.fetch":
                let response: DrelOAuthFetchResponse
                do {
                    response = try await broker.fetch(
                        gatewayIdentity: identity.gateway,
                        appID: identity.appID,
                        documentOrigin: identity.origin,
                        request: parameters
                    )
                } catch DrelOAuthError.authorizationRequired,
                        DrelOAuthError.invalidGrant {
                    let pairingRequestID = (parameters["pairingRequestId"] as? String)
                        ?? identity.parameters["pairing_request_id"]
                    _ = try await broker.authorizationRequest(
                        scopes: parameters["scopes"] as? [String] ?? [],
                        gatewayIdentity: identity.gateway,
                        appID: identity.appID,
                        documentOrigin: identity.origin,
                        pairingRequestID: pairingRequestID
                    )
                    response = try await broker.fetch(
                        gatewayIdentity: identity.gateway,
                        appID: identity.appID,
                        documentOrigin: identity.origin,
                        request: parameters
                    )
                }
                result = [
                    "status": response.status,
                    "headers": response.headers,
                    "bodyType": response.bodyType,
                    "body": bodyValue(response.body)
                ]
            case "authorization.revoke":
                try await broker.revoke(
                    gatewayIdentity: identity.gateway,
                    appID: identity.appID,
                    documentOrigin: identity.origin
                )
                result = ["status": "revoked"]
            default:
                throw DrelOAuthError.invalidRequest("unknown action")
            }
            send(["success": true].merging(result) { current, _ in current }, callbackID: callbackID, webView: webView)
        } catch {
            send(["success": false, "code": code(for: error), "error": message(for: error)], callbackID: callbackID, webView: webView)
        }
    }

    private func identity(from webView: WKWebView?) -> (gateway: String, appID: String, origin: String, parameters: [String: String]) {
        let runtime = HTMLAppRuntimeCenter.shared
        guard let context = DrelOAuthManagedContextStore.shared.current,
              context.gatewayIdentity == runtime.gatewayIdentity,
              runtime.trustRegistry.manifest(for: context.appID) != nil else {
            return ("", "", "", [:])
        }
        NSLog("[OAuthBridge] identity app=%@ origin=%@ params=%@", context.appID, context.origin, context.parameters)
        return (context.gatewayIdentity, context.appID, context.origin, context.parameters)
    }

    private func dictionary(from status: DrelOAuthGrantStatus) throws -> [String: Any] {
        var result: [String: Any] = ["available": status.available, "status": status.status]
        if let grantID = status.grantID { result["grantId"] = grantID }
        if let scope = status.scope { result["scope"] = scope }
        if let expiresIn = status.accessTokenExpiresIn { result["accessTokenExpiresIn"] = expiresIn }
        return result
    }

    private func bodyValue(_ body: DrelOAuthFetchBody) -> Any {
        switch body {
        case .json(let value): return value
        case .text(let value): return value
        case .base64(let value): return value
        }
    }

    private func code(for error: Error) -> String {
        switch error as? DrelOAuthError {
        case .manifestMissing, .manifestInvalid, .invalidRequest: return "invalid_request"
        case .scopeExceeded: return "scope_exceeded"
        case .pairingRequired: return "pairing_required"
        case .consentRequired: return "consent_required"
        case .networkUnavailable: return "network_unavailable"
        case .invalidGrant: return "invalid_grant"
        case .userCancelled: return "user_cancelled"
        case .keyUnavailable, .authorizationRequired: return "authorization_required"
        case nil: return "authorization_failed"
        }
    }

    private func message(for error: Error) -> String {
        switch error as? DrelOAuthError {
        case .manifestMissing: return "应用未声明授权配置"
        case .manifestInvalid: return "应用授权配置无效"
        case .invalidRequest(let detail): return "授权请求无效：\(detail)"
        case .scopeExceeded: return "请求的权限超出应用声明范围"
        case .pairingRequired: return "需要配对链接才能授权此应用"
        case .consentRequired: return "需要你确认授权"
        case .networkUnavailable: return "网络不可用，请稍后重试"
        case .invalidGrant: return "服务端拒绝了授权（可能未开启免配对授权，或配对链接已失效）"
        case .userCancelled: return "已取消授权"
        case .keyUnavailable: return "设备密钥不可用"
        case .authorizationRequired: return "尚未授权"
        case nil: return "authorization_failed"
        }
    }

    private func send(_ result: [String: Any], callbackID: String, webView: WKWebView?) {
        var payload = result
        payload["callbackId"] = callbackID
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let script = String(data: data, encoding: .utf8) else { return }
        webView?.evaluateJavaScript("window.BarkBridge.receiveResult(\(script));", completionHandler: nil)
    }
}

public final class DrelOAuthBrowserHostExtension: NSObject, WebBrowserHostExtension {
    private let broker: DrelOAuthBroker
    private let context: DrelOAuthManagedContext

    public init(broker: DrelOAuthBroker = DrelOAuthBroker.sharedBrowserBroker, context: DrelOAuthManagedContext) {
        self.broker = broker
        self.context = context
    }

    public func install(on webView: WKWebView, bridge: WebJavaScriptBridge) {
        DrelOAuthBridgeInstaller.install(on: webView, broker: broker, context: context)
    }
}

public enum DrelOAuthBridgeInstaller {
    private static let installedControllersLock = NSLock()
    private static var installedControllers: Set<ObjectIdentifier> = []
    public static let bridgeOverrideJavaScript = """
    (() => {
      if (window.__drelOAuthBridgeInstalled) return;
      const install = (bridge) => {
        if (!bridge || typeof bridge.callNative !== 'function' || window.__drelOAuthBridgeInstalled) return;
        const originalCallNative = bridge.callNative.bind(bridge);
        bridge.callNative = (action, params) => {
          if (!action || !action.startsWith('authorization.')) return originalCallNative(action, params);
          return new Promise((resolve, reject) => {
            const id = 'oauth_' + Date.now() + '_' + Math.random().toString(36).slice(2);
            // BarkBridge.receiveResult() expects {resolve, reject} entries and settles them
            // itself (success !== false → resolve, otherwise reject(new Error(result.error))).
            const callbacks = bridge._callbacks || bridge.callbacks || (bridge._callbacks = {});
            callbacks[id] = { resolve, reject };
            window.webkit.messageHandlers.DrelOAuthBridge.postMessage({
              action,
              params: params || {},
              messageId: id,
              callbackId: id
            });
          });
        };
        window.__drelOAuthBridgeInstalled = true;
        window.__drelOAuthBridgeTeardown = () => {
          bridge.callNative = originalCallNative;
          delete window.__drelOAuthBridgeInstalled;
          delete window.__drelOAuthBridgeTeardown;
        };
      };
      if (window.BarkBridge) {
        install(window.BarkBridge);
      } else {
        let nativeBridge;
        Object.defineProperty(window, 'BarkBridge', {
          configurable: true,
          get: () => nativeBridge,
          set: (bridge) => {
            nativeBridge = bridge;
            install(bridge);
          }
        });
      }
    })();
    """

    public static func install(
        on webView: WKWebView,
        broker: DrelOAuthBroker,
        context: DrelOAuthManagedContext
    ) {
        NSLog("[OAuthInstall] install on webView=%@ app=%@ origin=%@", webView.url?.absoluteString ?? "nil", context.appID, context.origin)
        let controller = webView.configuration.userContentController
        controller.removeScriptMessageHandler(forName: DrelOAuthBridgeHandler.messageHandlerName)
        controller.add(DrelOAuthBridgeHandler(broker: broker), name: DrelOAuthBridgeHandler.messageHandlerName)
        installedControllersLock.lock()
        let controllerID = ObjectIdentifier(controller)
        let shouldInstallScript = !installedControllers.contains(controllerID)
        if shouldInstallScript { installedControllers.insert(controllerID) }
        installedControllersLock.unlock()
        if shouldInstallScript {
            controller.addUserScript(WKUserScript(
                source: bridgeOverrideJavaScript,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            ))
        }
        webView.evaluateJavaScript(bridgeOverrideJavaScript, completionHandler: nil)
    }

    @MainActor
    public static func prepareLaunch(context: DrelOAuthManagedContext) {
        DrelOAuthManagedContextStore.shared.set(context)
    }

    @MainActor
    public static func attachIfPossible(
        broker: DrelOAuthBroker = DrelOAuthBroker.sharedBrowserBroker,
        context: DrelOAuthManagedContext? = nil
    ) {
        if let context { DrelOAuthManagedContextStore.shared.set(context) }
        guard DrelOAuthManagedContextStore.shared.current != nil,
              let browser = WebBrowserManager.shared.getCurrentBrowser(),
              let webView = findWebView(in: browser.view) else { return }
        install(
            on: webView,
            broker: broker,
            context: DrelOAuthManagedContextStore.shared.current!
        )
    }

    @MainActor
    public static func resetBridgeState() {
        DrelOAuthManagedContextStore.shared.set(nil)
        guard let browser = WebBrowserManager.shared.getCurrentBrowser(),
              let webView = findWebView(in: browser.view) else { return }
        let controller = webView.configuration.userContentController
        controller.removeScriptMessageHandler(forName: DrelOAuthBridgeHandler.messageHandlerName)
        installedControllersLock.lock()
        installedControllers.remove(ObjectIdentifier(controller))
        installedControllersLock.unlock()
        webView.evaluateJavaScript("window.__drelOAuthBridgeTeardown?.()", completionHandler: nil)
    }

    @MainActor
    private static func findWebView(in view: UIView) -> WKWebView? {
        if let webView = view as? WKWebView { return webView }
        for child in view.subviews {
            if let webView = findWebView(in: child) { return webView }
        }
        return nil
    }
}
