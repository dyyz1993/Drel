import Foundation
import XCTest
@testable import Drel

final class DrelExternalPageLinkTests: XCTestCase {
    private func link(_ pages: String...) throws -> URL {
        var link = URLComponents()
        link.scheme = "drel"
        link.host = "open"
        link.queryItems = pages.map { URLQueryItem(name: "url", value: $0) }
        return try XCTUnwrap(link.url)
    }

    func testPreservesHTTPSPagePathQueryAndFragment() throws {
        let page = "https://example.org/help?query=a%20b&tab=2#intro"
        XCTAssertEqual(DrelExternalPageLink.destination(from: try link(page))?.absoluteString, page)
    }

    func testRequiresExactlyOneTarget() throws {
        let page = "https://example.org"
        XCTAssertNil(DrelExternalPageLink.destination(from: try link()))
        XCTAssertNil(DrelExternalPageLink.destination(from: try link(page, page)))
    }

    func testDoesNotHandleRegisteredAppsOrOtherSchemes() throws {
        for source in ["drel://app?url=https://example.org", "other://open?url=https://example.org"] {
            XCTAssertNil(DrelExternalPageLink.destination(from: try XCTUnwrap(URL(string: source))))
        }
    }

    func testRejectsNonHTTPSMissingHostAndCredentials() throws {
        for page in ["http://example.org", "https:///empty", "https://name@example.org", "file:///example"] {
            XCTAssertNil(DrelExternalPageLink.destination(from: try link(page)), page)
        }
    }

    func testLimitUsesTheDecodedURLByteCount() throws {
        let prefix = "https://example.org/"
        let page = prefix + String(repeating: "a", count: 4096 - prefix.utf8.count)
        XCTAssertNotNil(DrelExternalPageLink.destination(from: try link(page)))
        XCTAssertNil(DrelExternalPageLink.destination(from: try link(page + "a")))
    }
}
