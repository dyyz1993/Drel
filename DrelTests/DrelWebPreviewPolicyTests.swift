import XCTest
@testable import Drel

final class DrelWebPreviewPolicyTests: XCTestCase {
    private let assetHost = "p-0123456789abcdef0123456789abcdef.vot.19930810.xyz"
    private let otherAssetHost = "p-abcdef0123456789abcdef0123456789.vot.19930810.xyz"

    func testLaterNavigationCancellationIsNotPresentedAsFailure() {
        XCTAssertFalse(DrelWebPreviewPolicy.shouldReportLaterNavigationFailure(URLError(.cancelled)))
        XCTAssertTrue(DrelWebPreviewPolicy.shouldReportLaterNavigationFailure(URLError(.timedOut)))
        XCTAssertTrue(DrelWebPreviewPolicy.shouldReportLaterNavigationFailure(
            NSError(domain: "other", code: NSURLErrorCancelled)
        ))
    }

    func testGrantPreservesShortLivedURL() throws {
        let raw = "https://\(assetHost):8443/__grant?t=payload.signature"
        XCTAssertEqual(try XCTUnwrap(DrelWebPreviewPolicy.grantURL(raw)).absoluteString, raw)
    }

    func testRejectsNonAssetOriginsAndAlternateGrantShapes() {
        for raw in [
            "http://\(assetHost):8443/__grant?t=payload.signature",
            "https://\(assetHost)/__grant?t=payload.signature",
            "https://user@\(assetHost):8443/__grant?t=payload.signature",
            "https://\(assetHost).example.org:8443/__grant?t=payload.signature",
            "https://vot.19930810.xyz:8443/__grant?t=payload.signature",
            "https://\(assetHost):8443/__share/token",
            "https://\(assetHost):8443/__grant?t=payload.signature&t=other.signature",
            "https://\(assetHost):8443/__grant?t=payload.signature&download=1",
            "https://\(assetHost):8443/__grant?t=payload.signature#fragment"
        ] {
            XCTAssertNil(DrelWebPreviewPolicy.grantURL(raw))
        }
    }

    func testOnlyAllowsTheSameAssetAfterRedeemingGrant() throws {
        let grant = try XCTUnwrap(DrelWebPreviewPolicy.grantURL(
            "https://\(assetHost):8443/__grant?t=payload.signature"
        ))
        func allows(_ raw: String) throws -> Bool {
            DrelWebPreviewPolicy.allowsNavigation(try XCTUnwrap(URL(string: raw)), from: grant)
        }
        XCTAssertTrue(try allows("https://\(assetHost):8443/"))
        XCTAssertFalse(try allows("https://\(otherAssetHost):8443/"))
        XCTAssertFalse(try allows("https://vot.19930810.xyz:8443/open/resource"))
        XCTAssertFalse(try allows("https://\(assetHost):443/"))
        XCTAssertFalse(try allows("https://user@\(assetHost):8443/"))
    }

    func testOnlyTheVerifiedOfflineEntryOrVOTOriginMayCall() throws {
        let verified = URL(fileURLWithPath: "/signed-vot-package/index.html")
        XCTAssertTrue(DrelWebPreviewPolicy.allowsSource(verified, verifiedEntry: verified))
        XCTAssertFalse(DrelWebPreviewPolicy.allowsSource(verified, verifiedEntry: nil))
        XCTAssertFalse(DrelWebPreviewPolicy.allowsSource(
            URL(fileURLWithPath: "/signed-vot-package/other.html"), verifiedEntry: verified
        ))
        for (raw, expected) in [
            ("https://vot.19930810.xyz:8443/", true),
            ("https://vot.19930810.xyz/", false),
            ("https://\(assetHost):8443/", false),
            ("https://vot.19930810.xyz.example.org:8443/", false)
        ] {
            XCTAssertEqual(DrelWebPreviewPolicy.allowsSource(
                try XCTUnwrap(URL(string: raw)), verifiedEntry: verified
            ), expected)
        }
    }
}
