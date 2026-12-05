import Foundation
import WebBridgeKit

/// Decides which registered app a document belongs to when a page asks to be
/// added to the home grid.
///
/// `HTMLAppManifest.allows(documentURL:)` only compares origins. Several apps
/// can share one origin (the Drel test apps and the SDK Lab all live on
/// drel.app), so an origin-only lookup let the lab page activate whichever
/// drel.app app had been registered first. A document is owned only when it
/// sits under the manifest's own start directory, or matches a route that
/// the manifest declares.
enum DrelHomeScreenScope {
    /// The manifest that owns `documentURL`, or nil when the page belongs to
    /// no registered app. When several manifests own it, the one with the
    /// deepest start directory wins. A document the host itself owns (the SDK
    /// Lab page) belongs to no app even when an app's start URL sits at the
    /// origin root and would otherwise claim the whole origin.
    static func owner(
        of documentURL: URL,
        origin: String,
        manifests: [HTMLAppManifest],
        isHostOwnedDocument: (URL) -> Bool = { _ in false }
    ) -> HTMLAppManifest? {
        guard HTMLAppOrigin.canonicalOrigin(forDocumentURL: documentURL) == origin else { return nil }
        guard !isHostOwnedDocument(documentURL) else { return nil }
        var best: (manifest: HTMLAppManifest, depth: Int)?
        for manifest in manifests where owns(documentURL, manifest) {
            let depth = startDirectoryDepth(of: manifest)
            if best.map({ depth > $0.depth }) ?? true {
                best = (manifest, depth)
            }
        }
        return best?.manifest
    }

    static func owns(_ documentURL: URL, _ manifest: HTMLAppManifest) -> Bool {
        guard manifest.allows(documentURL: documentURL) else { return false }
        let documentPath = Self.normalizedPath(documentURL.path)
        if let startURL = URL(string: manifest.startURL),
           components(of: documentPath).starts(with: components(of: startDirectory(of: startURL.path))) {
            return true
        }
        return manifest.allows(route: documentPath)
    }

    private static func startDirectoryDepth(of manifest: HTMLAppManifest) -> Int {
        guard let startURL = URL(string: manifest.startURL) else { return 0 }
        return components(of: startDirectory(of: startURL.path)).count
    }

    /// The directory a start URL lives in: `/test/actions/v1/index.html`
    /// belongs to `/test/actions/v1`; a start URL at the root owns the root.
    private static func startDirectory(of startPath: String) -> String {
        if startPath.isEmpty || startPath == "/" { return "/" }
        if startPath.hasSuffix("/") { return startPath }
        return (startPath as NSString).deletingLastPathComponent
    }

    private static func normalizedPath(_ path: String) -> String {
        path.isEmpty ? "/" : path
    }

    private static func components(of path: String) -> [String] {
        path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    }
}
