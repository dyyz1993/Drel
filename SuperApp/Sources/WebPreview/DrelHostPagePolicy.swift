import Foundation
import WebKit

/// Where a host-owned page may go. Pure, so the rules are unit-testable
/// without constructing a `WKNavigationAction` (which cannot be built).
enum DrelHostPagePolicy {
    /// A navigation may proceed only in the main frame, as GET or HEAD, and
    /// only to a URL the page family allows. A request with no target frame
    /// (a new window) is cancelled here as well: `isMainFrame` is false for it.
    static func navigationDecision(
        url: URL?,
        isMainFrame: Bool,
        method: String,
        allowsURL: (URL) -> Bool
    ) -> WKNavigationActionPolicy {
        guard isMainFrame,
              let url,
              ["GET", "HEAD"].contains(method),
              allowsURL(url) else {
            return .cancel
        }
        return .allow
    }

    /// The same decision for a real navigation action: main frame, or
    /// cancelled (a request with no target frame is a new window).
    static func navigationDecision(
        for action: WKNavigationAction,
        allowsURL: (URL) -> Bool
    ) -> WKNavigationActionPolicy {
        navigationDecision(
            url: action.request.url,
            isMainFrame: action.targetFrame?.isMainFrame == true,
            method: action.request.httpMethod ?? "GET",
            allowsURL: allowsURL
        )
    }
}
