import Foundation

enum DrelWebPreviewPolicy {
    static let appID = "app.vot.19930810.xyz"
    static let sourceOrigin = "https://vot.19930810.xyz:8443"
    private static let assetHostSuffix = ".vot.19930810.xyz"
    private static let port = 8443

    static func allowsSource(_ url: URL, verifiedEntry: URL?) -> Bool {
        if url.isFileURL {
            guard let verifiedEntry, verifiedEntry.isFileURL else { return false }
            return url.standardizedFileURL.path == verifiedEntry.standardizedFileURL.path
        }
        return acceptsHTTPS(url) && url.host?.lowercased() == "vot.19930810.xyz"
    }

    static func grantURL(_ raw: String) -> URL? {
        guard raw.utf8.count <= 4096,
              let url = URL(string: raw),
              url.absoluteString == raw,
              acceptsHTTPS(url),
              let host = url.host?.lowercased(),
              host.hasSuffix(assetHostSuffix),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.percentEncodedPath == "/__grant",
              components.fragment == nil,
              let items = components.queryItems, items.count == 1,
              items[0].name == "t",
              let token = items[0].value,
              token.range(of: #"^[a-zA-Z0-9_-]+\.[a-zA-Z0-9_-]+$"#, options: .regularExpression) != nil else {
            return nil
        }
        let label = String(host.dropLast(assetHostSuffix.count))
        guard label.range(of: #"^p-[a-f0-9]{32}$"#, options: .regularExpression) != nil else { return nil }
        return url
    }

    static func allowsNavigation(_ url: URL, from grant: URL) -> Bool {
        acceptsHTTPS(url) && url.host?.lowercased() == grant.host?.lowercased()
    }

    private static func acceptsHTTPS(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.port == port && url.user == nil && url.password == nil
    }
}
