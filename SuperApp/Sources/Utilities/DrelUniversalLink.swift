import Foundation

/// Converts `https://drel.app/launch…` universal links into the existing
/// `drel://` handoff contract so both entry points share one trust boundary.
enum DrelUniversalLink {
    private static let launchHosts: Set<String> = ["drel.app", "www.drel.app"]
    private static let launchPath = "/launch"

    /// Returns the equivalent `drel://app` or `drel://open` URL, or nil when
    /// the URL is not a Drel launch link.
    static func drelURL(from url: URL) -> URL? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              let host = components.host?.lowercased(),
              launchHosts.contains(host),
              isLaunchPath(components.path) else {
            return nil
        }

        let queryItems = components.queryItems ?? []
        if let appID = appID(queryItems: queryItems, path: components.path) {
            return appLinkURL(appID: appID, queryItems: queryItems)
        }
        if let targetURL = externalHTTPSURL(queryItems: queryItems) {
            return openLinkURL(targetURL: targetURL)
        }
        return nil
    }

    private static func isLaunchPath(_ path: String) -> Bool {
        path == launchPath || path == launchPath + "/" || path.hasPrefix(launchPath + "/")
    }

    private static func appID(queryItems: [URLQueryItem], path: String) -> String? {
        if let value = queryItems.first(where: { $0.name == "app_id" })?.value,
           !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return value
        }

        let components = path.split(separator: "/").map(String.init)
        guard components.count > 1, !components[1].isEmpty else { return nil }
        return components[1]
    }

    private static func appLinkURL(appID: String, queryItems: [URLQueryItem]) -> URL? {
        var components = URLComponents()
        components.scheme = "drel"
        components.host = "app"

        var items = [URLQueryItem(name: "app_id", value: appID)]
        if let route = queryItems.first(where: { $0.name == "route" })?.value,
           !route.isEmpty {
            items.append(URLQueryItem(name: "route", value: route))
        }
        items.append(contentsOf: queryItems.filter { $0.name.hasPrefix("param_") })
        components.queryItems = items
        return components.url
    }

    private static func externalHTTPSURL(queryItems: [URLQueryItem]) -> URL? {
        guard let rawValue = queryItems.first(where: { $0.name == "url" })?.value,
              let url = URL(string: rawValue),
              url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false,
              url.user == nil,
              url.password == nil else {
            return nil
        }
        return url
    }

    private static func openLinkURL(targetURL: URL) -> URL? {
        var components = URLComponents()
        components.scheme = "drel"
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "url", value: targetURL.absoluteString)]
        return components.url
    }
}

extension AppDelegate {
    /// `https://drel.app/launch…` is the universal-link form of the custom
    /// scheme. Convert it to the existing `drel://` contract and reuse the
    /// same trust, OAuth, and routing path.
    func handleUniversalLink(_ url: URL) -> Bool {
        guard let targetURL = DrelUniversalLink.drelURL(from: url) else {
            return false
        }
        return handleDrelExternalURL(targetURL)
    }
}
