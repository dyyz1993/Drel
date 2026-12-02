import XCTest
import WebKit
@testable import Drel

final class DrelVConsoleTests: XCTestCase {
    private var savedSetting: Bool = false

    override func setUp() {
        super.setUp()
        savedSetting = DrelVConsole.isEnabledBySetting
    }

    override func tearDown() {
        DrelVConsole.isEnabledBySetting = savedSetting
        super.tearDown()
    }

    func testBundledLibraryIsPresentAndBootstrapsIntoADocumentStartScript() {
        let source = try? XCTUnwrap(DrelVConsole.scriptSource())
        XCTAssertNotNil(source)
        XCTAssertTrue(source?.contains("vConsole v3.15.1") == true, "the bundled vConsole must be the pinned 3.15.1 build")
        XCTAssertTrue(source?.contains("window.__drelVConsole = new window.VConsole(") == true)
        XCTAssertLessThan((source?.range(of: "Licensed under the MIT License")?.lowerBound ?? source!.endIndex),
                          source!.range(of: "window.__drelVConsole")!.lowerBound,
                          "the MIT notice must travel with the library")

        let script = try? XCTUnwrap(DrelVConsole.makeUserScript())
        XCTAssertEqual(script?.injectionTime, .atDocumentStart)
        XCTAssertEqual(script?.isForMainFrameOnly, true)
        XCTAssertEqual(script?.source, source)
    }

    func testLaunchParameterOverridesTheSettingsToggle() {
        DrelVConsole.isEnabledBySetting = false
        XCTAssertFalse(DrelVConsole.shouldEnable(parameters: [:]))
        XCTAssertTrue(DrelVConsole.shouldEnable(parameters: ["vconsole": "1"]))
        XCTAssertTrue(DrelVConsole.shouldEnable(parameters: ["vconsole": " ON "]))

        DrelVConsole.isEnabledBySetting = true
        XCTAssertTrue(DrelVConsole.shouldEnable(parameters: [:]))
        XCTAssertTrue(DrelVConsole.shouldEnable(parameters: ["vconsole": "unexpected"]))
        XCTAssertFalse(DrelVConsole.shouldEnable(parameters: ["vconsole": "0"]))
        XCTAssertFalse(DrelVConsole.shouldEnable(parameters: ["vconsole": "off"]))
    }

    @MainActor
    func testInstallAddsTheScriptOncePerWebViewController() throws {
        let source = try XCTUnwrap(DrelVConsole.scriptSource())
        let webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        let controller = webView.configuration.userContentController
        let before = controller.userScripts.count

        DrelVConsole.install(into: webView)
        DrelVConsole.install(into: webView)

        XCTAssertEqual(controller.userScripts.count, before + 1, "the same web view must not stack duplicate user scripts")
        XCTAssertEqual(controller.userScripts.last?.source, source)
        XCTAssertEqual(controller.userScripts.last?.injectionTime, .atDocumentStart)
    }
}
