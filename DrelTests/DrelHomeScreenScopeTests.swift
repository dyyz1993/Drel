import XCTest
import WebBridgeKit
@testable import Drel

final class DrelHomeScreenScopeTests: XCTestCase {
    private let drelOrigin = "https://drel.app"

    private func manifest(
        _ appID: String,
        startURL: String,
        origin: String,
        routes: [String]
    ) -> HTMLAppManifest {
        HTMLAppManifest(
            appID: appID,
            name: appID,
            startURL: startURL,
            allowedOrigins: [origin],
            capabilities: [],
            routes: routes,
            cache: HTMLAppCachePolicy(strategy: .networkOnly, version: "1", persistent: false)
        )
    }

    /// The app that was on the user's phone: registered under drel.app, start
    /// page under /test/safearea/.
    private func safeAreaProbe() -> HTMLAppManifest {
        manifest(
            "app.safearea.test",
            startURL: "\(drelOrigin)/test/safearea/index.html",
            origin: drelOrigin,
            routes: ["/test/safearea/index.html"]
        )
    }

    private func owner(_ urlString: String, origin: String? = nil, _ manifests: [HTMLAppManifest]) throws -> String? {
        let url = try XCTUnwrap(URL(string: urlString), "\(urlString) is not a URL")
        return DrelHomeScreenScope.owner(
            of: url,
            origin: origin ?? HTMLAppOrigin.canonicalOrigin(forDocumentURL: url) ?? "",
            manifests: manifests
        )?.appID
    }

    // MARK: - The defect (device: Drel 177, iPhone 13)

    func testLabPageIsNotOwnedByASiblingAppOnTheSameOrigin() throws {
        let manifests = [safeAreaProbe()]
        XCTAssertNil(try owner("https://drel.app/lab/v1/", manifests))
        XCTAssertNil(try owner("https://drel.app/lab/v1/?id=sensors#top", manifests))
        XCTAssertNil(try owner("https://drel.app/", manifests))
    }

    func testTheOldOriginOnlyLookupWouldHaveResolvedTheLabPage() {
        let page = URL(string: "https://drel.app/lab/v1/")!
        // Origin-level membership is what the previous provider relied on.
        XCTAssertTrue(safeAreaProbe().allows(documentURL: page))
        // Path-level ownership is what replaces it.
        XCTAssertFalse(DrelHomeScreenScope.owns(page, safeAreaProbe()))
    }

    /// A root start URL owns the whole origin by the directory rule, so on a
    /// phone where the sibling app is registered at the root the lab page
    /// would still be claimed. The lab is a host-owned document: it belongs
    /// to no app regardless of what else shares its origin.
    func testHostOwnedLabPageIsNeverClaimedEvenByARootStartApp() throws {
        let rootApp = manifest(
            "app.root.test",
            startURL: "\(drelOrigin)/index.html",
            origin: drelOrigin,
            routes: ["/index.html"]
        )
        let lab = URL(string: "https://drel.app/lab/v1/")!
        XCTAssertEqual(rootApp.appID, DrelHomeScreenScope.owner(of: lab, origin: drelOrigin, manifests: [rootApp])?.appID,
                       "precondition: a root start URL claims the whole origin")
        let owner = DrelHomeScreenScope.owner(
            of: lab, origin: drelOrigin, manifests: [rootApp],
            isHostOwnedDocument: SDKLabBridgeHost.LabSite.isLabURL
        )
        XCTAssertNil(owner, "the SDK Lab page must never resolve to an app")
        // The exclusion is limited to the lab: another page on the origin
        // still resolves to the root app.
        let other = URL(string: "https://drel.app/other/page.html")!
        XCTAssertEqual(
            rootApp.appID,
            DrelHomeScreenScope.owner(of: other, origin: drelOrigin, manifests: [rootApp],
                                     isHostOwnedDocument: SDKLabBridgeHost.LabSite.isLabURL)?.appID
        )
    }

    // MARK: - Ownership

    func testAppOwnsItsStartPageAndPagesUnderItsStartDirectory() throws {
        let manifests = [safeAreaProbe()]
        XCTAssertEqual(try owner("https://drel.app/test/safearea/index.html", manifests), "app.safearea.test")
        XCTAssertEqual(try owner("https://drel.app/test/safearea/help.html?section=2", manifests), "app.safearea.test")
        XCTAssertEqual(try owner("https://drel.app/test/safearea/", manifests), "app.safearea.test")
    }

    func testADeclaredRouteOutsideTheStartDirectoryIsOwned() throws {
        let shareApp = manifest(
            "app.share",
            startURL: "\(drelOrigin)/app/index.html",
            origin: drelOrigin,
            routes: ["/app/index.html", "/s/:id"]
        )
        let manifests = [shareApp]
        XCTAssertEqual(try owner("https://drel.app/s/42", manifests), "app.share")
        XCTAssertNil(try owner("https://drel.app/s", manifests))
    }

    func testRootStartURLVOTStyleAppOwnsItsWholeOrigin() throws {
        let origin = "https://vot.19930810.xyz:8443"
        let vot = manifest(
            "app.vot.19930810.xyz",
            startURL: "\(origin)/",
            origin: origin,
            routes: ["/"]
        )
        let manifests = [vot]
        XCTAssertEqual(try owner("\(origin)/", manifests), "app.vot.19930810.xyz")
        XCTAssertEqual(try owner("\(origin)/bots/7?tab=chat", manifests), "app.vot.19930810.xyz")
        XCTAssertEqual(try owner("\(origin)/index.html", manifests), "app.vot.19930810.xyz")
    }

    func testStartURLAtTheOriginRootWithoutAPathOwnsTheWholeOrigin() throws {
        let gyro = manifest(
            "dev.gyro.offline",
            startURL: "https://gyro.drel.app",
            origin: "https://gyro.drel.app",
            routes: ["/"]
        )
        XCTAssertEqual(try owner("https://gyro.drel.app/bridge-gyro.v11.html", [gyro]), "dev.gyro.offline")
    }

    // MARK: - Several apps on one origin

    func testSiblingAppsOnOneOriginEachOwnTheirOwnPages() throws {
        let actions = manifest(
            "dev.drel.action-demo",
            startURL: "\(drelOrigin)/test/actions/v1/index.html",
            origin: drelOrigin,
            routes: ["/test/actions/v1/index.html"]
        )
        let manifests = [actions, safeAreaProbe()]
        XCTAssertNil(try owner("https://drel.app/lab/v1/", manifests))
        XCTAssertEqual(try owner("https://drel.app/test/actions/v1/index.html", manifests), "dev.drel.action-demo")
        XCTAssertEqual(try owner("https://drel.app/test/safearea/index.html", manifests), "app.safearea.test")
        XCTAssertNil(try owner("https://drel.app/test/template/v1/index.html", manifests))
    }

    func testTheDeepestStartDirectoryWinsOverAnAppStartedAtTheRoot() throws {
        let rootApp = manifest(
            "app.root",
            startURL: "\(drelOrigin)/index.html",
            origin: drelOrigin,
            routes: ["/index.html"]
        )
        let manifests = [rootApp, safeAreaProbe()]
        XCTAssertEqual(try owner("https://drel.app/test/safearea/index.html", manifests), "app.safearea.test")
        XCTAssertEqual(try owner("https://drel.app/index.html", manifests), "app.root")
        XCTAssertEqual(try owner("https://drel.app/other.html", manifests), "app.root")
    }

    // MARK: - Boundaries

    func testPrefixesMatchWholePathComponentsOnly() throws {
        let manifests = [safeAreaProbe()]
        XCTAssertNil(try owner("https://drel.app/test/safeareax/index.html", manifests))
        XCTAssertNil(try owner("https://drel.app/test/safearea-backup/index.html", manifests))
    }

    func testAnotherOriginIsNeverOwned() throws {
        let manifests = [safeAreaProbe()]
        XCTAssertNil(try owner("https://vot.19930810.xyz:8443/test/safearea/index.html", manifests))
        XCTAssertNil(try owner("https://drel.app.evil.example/test/safearea/index.html", manifests))
    }

    func testTheCallerOriginMustMatchTheDocument() throws {
        let manifests = [safeAreaProbe()]
        XCTAssertNil(try owner("https://drel.app/test/safearea/index.html", origin: "https://other.app", manifests))
    }
}
