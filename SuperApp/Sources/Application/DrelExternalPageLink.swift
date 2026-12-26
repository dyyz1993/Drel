import Foundation

/// The plain-page form of drel://open is separate from registered HTML app links.
enum DrelExternalPageLink {
    static func destination(from url: URL) -> URL? {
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
}
