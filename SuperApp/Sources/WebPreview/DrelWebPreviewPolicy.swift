import Foundation

enum DrelWebPreviewPolicy {
    static let appID = "app.vot.19930810.xyz"
    #if DEBUG && DREL_ISOLATED_PREVIEW_TEST
    static var qaSourceURL: URL? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "DrelQASourceURL") as? String,
              let url = URL(string: value), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
        return url
    }
    static var sourceOrigin: String {
        guard let url = qaSourceURL, let host = url.host else { return "" }
        return "https://\(host.lowercased())\(url.port.map { ":\($0)" } ?? "")"
    }
    private static var assetHostSuffix: String {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "DrelQAAssetHostSuffix") as? String,
              value.range(of: #"^\.[a-z0-9.-]+$"#, options: .regularExpression) != nil else { return "" }
        return value
    }
    private static var port: Int { qaSourceURL?.port ?? 443 }
    static func allowsQACertificate(host: String, port: Int) -> Bool {
        guard self.port == port, !sourceOrigin.isEmpty else { return false }
        let host = host.lowercased()
        if host == qaSourceURL?.host?.lowercased() { return true }
        guard !assetHostSuffix.isEmpty, host.hasSuffix(assetHostSuffix) else { return false }
        let label = String(host.dropLast(assetHostSuffix.count))
        return label.range(of: #"^p-[a-f0-9]{32}$"#, options: .regularExpression) != nil
    }
    #else
    static let sourceOrigin = "https://vot.19930810.xyz:8443"
    private static let assetHostSuffix = ".vot.19930810.xyz"
    private static let port = 8443
    #endif

    static func allowsSource(_ url: URL, verifiedEntry: URL?) -> Bool {
        if url.isFileURL {
            guard let verifiedEntry, verifiedEntry.isFileURL else { return false }
            return url.standardizedFileURL.path == verifiedEntry.standardizedFileURL.path
        }
        #if DEBUG && DREL_ISOLATED_PREVIEW_TEST
        return !sourceOrigin.isEmpty && acceptsHTTPS(url)
            && url.host?.lowercased() == qaSourceURL?.host?.lowercased()
        #else
        return acceptsHTTPS(url) && url.host?.lowercased() == "vot.19930810.xyz"
        #endif
    }

    static func grantURL(_ raw: String) -> URL? {
        guard raw.utf8.count <= 4096,
              let url = URL(string: raw),
              url.absoluteString == raw,
              acceptsHTTPS(url),
              let host = url.host?.lowercased(),
              !assetHostSuffix.isEmpty, host.hasSuffix(assetHostSuffix),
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

    static func shouldReportLaterNavigationFailure(_ error: Error) -> Bool {
        let error = error as NSError
        return !(error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled)
    }

    private static func acceptsHTTPS(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && (url.port ?? 443) == port && url.user == nil && url.password == nil
    }
}
