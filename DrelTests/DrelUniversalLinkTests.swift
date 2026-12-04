import XCTest
@testable import Drel

final class DrelUniversalLinkTests: XCTestCase {
    func testLaunchQueryBecomesDrelAppLink() throws {
        let url = try XCTUnwrap(URL(string: "https://drel.app/launch?app_id=dev.drel.demo&route=%2Freports%2F42&param_title=%E6%97%A5%E6%8A%A5"))
        let target = try XCTUnwrap(DrelUniversalLink.drelURL(from: url))
        let components = try XCTUnwrap(URLComponents(url: target, resolvingAgainstBaseURL: false))
        let items = try XCTUnwrap(components.queryItems)
        XCTAssertEqual(target.scheme, "drel")
        XCTAssertEqual(target.host, "app")
        XCTAssertEqual(items.first(where: { $0.name == "app_id" })?.value, "dev.drel.demo")
        XCTAssertEqual(items.first(where: { $0.name == "route" })?.value, "/reports/42")
        XCTAssertEqual(items.first(where: { $0.name == "param_title" })?.value, "日报")
    }

    func testLaunchPathBecomesDrelAppLink() throws {
        let url = try XCTUnwrap(URL(string: "https://drel.app/launch/dev.drel.demo"))
        let target = try XCTUnwrap(DrelUniversalLink.drelURL(from: url))
        XCTAssertEqual(target.host, "app")
        XCTAssertTrue(target.query?.contains("app_id=dev.drel.demo") == true)
    }

    func testLaunchQueryBecomesDrelOpenLink() throws {
        let url = try XCTUnwrap(URL(string: "https://drel.app/launch?url=https%3A%2F%2Fexample.com%2Fpage%3Fa%3D1"))
        let target = try XCTUnwrap(DrelUniversalLink.drelURL(from: url))
        let components = try XCTUnwrap(URLComponents(url: target, resolvingAgainstBaseURL: false))
        let items = try XCTUnwrap(components.queryItems)
        XCTAssertEqual(target.host, "open")
        XCTAssertEqual(items.first(where: { $0.name == "url" })?.value, "https://example.com/page?a=1")
    }

    func testRejectsNonDrelHostsAndNonHTTPSLinks() throws {
        let wrongHost = try XCTUnwrap(URL(string: "https://example.com/launch?app_id=dev.drel.demo"))
        XCTAssertNil(DrelUniversalLink.drelURL(from: wrongHost))

        let wrongScheme = try XCTUnwrap(URL(string: "http://drel.app/launch?app_id=dev.drel.demo"))
        XCTAssertNil(DrelUniversalLink.drelURL(from: wrongScheme))

        let wrongPath = try XCTUnwrap(URL(string: "https://drel.app/other?app_id=dev.drel.demo"))
        XCTAssertNil(DrelUniversalLink.drelURL(from: wrongPath))
    }
}
