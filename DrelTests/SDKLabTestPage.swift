import WebKit
import XCTest
@testable import Drel
@testable import WebBridgeKit

/// Keep the inline Lab document alive until the bridge and any event sink have replied.
/// Both WKWebView.navigationDelegate and the bridge's web view reference are weak.
@MainActor
final class SDKLabTestPage: NSObject, WKNavigationDelegate {
    private enum LoadError: Error {
        case navigationDidNotStart
        case webContentProcessTerminated
        case documentNotReady(XCTWaiter.Result)
        case unexpectedDocumentURL
    }

    let bridge = WebJavaScriptBridge()
    let webView: WKWebView
    private let loaded = XCTestExpectation(description: "lab document loaded")
    private var outcome: Result<Void, Error>?

    private init(configuration: WKWebViewConfiguration) {
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        bridge.isHostOwnedDocument = SDKLabBridgeHost.LabSite.isLabURL
        bridge.setWebView(webView)
    }

    static func load(
        html: String = "<!doctype html><title>lab</title>",
        configuration: WKWebViewConfiguration? = nil
    ) async throws -> SDKLabTestPage {
        let page = SDKLabTestPage(configuration: configuration ?? WKWebViewConfiguration())
        do {
            try await page.loadDocument(html)
            return page
        } catch {
            page.close()
            throw error
        }
    }

    private func loadDocument(_ html: String) async throws {
        webView.navigationDelegate = self
        guard webView.loadHTMLString(html, baseURL: SDKLabBridgeHost.LabSite.pageURL) != nil else {
            throw LoadError.navigationDidNotStart
        }
        let wait = await XCTWaiter.fulfillment(of: [loaded], timeout: 15)
        guard wait == .completed, let outcome else { throw LoadError.documentNotReady(wait) }
        try outcome.get()
        guard SDKLabBridgeHost.LabSite.isLabURL(webView.url) else { throw LoadError.unexpectedDocumentURL }
    }

    func close() {
        webView.navigationDelegate = nil
        webView.stopLoading()
    }

    private func finish(_ result: Result<Void, Error>) {
        guard outcome == nil else { return }
        outcome = result
        loaded.fulfill()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finish(.success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(.failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(.failure(error))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(.failure(LoadError.webContentProcessTerminated))
    }
}
