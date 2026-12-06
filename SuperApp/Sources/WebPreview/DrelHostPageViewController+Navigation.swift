import UIKit
import WebKit

// MARK: - Navigation and media policy
//
// New windows need no separate delegate method: a request that targets no
// frame (`targetFrame == nil`) fails `isMainFrame` in the policy below and is
// cancelled, and `javaScriptCanOpenWindowsAutomatically` is off.

extension DrelHostPageViewController: WKNavigationDelegate, WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        decisionHandler(DrelHostPagePolicy.navigationDecision(for: action, allowsURL: document.allowsURL))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        backButton.isEnabled = webView.canGoBack
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        backButton.isEnabled = webView.canGoBack
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        backButton.isEnabled = webView.canGoBack
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish()
    }

    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping (WKPermissionDecision) -> Void
    ) {
        // The examples read sensors through the bridge; none of them gets the
        // page-level camera or microphone.
        decisionHandler(.deny)
    }
}
