import XCTest
@testable import Drel

/// The example registry, the pages on disk and the catalogue, checked in both
/// directions. `tools/test-drel-lab-examples.mjs` runs the same checks in CI,
/// where `DrelTests` do not run.
final class SDKLabExampleAppsTests: XCTestCase {
    private func repositoryRoot() -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    private func examplesRoot() -> URL {
        repositoryRoot().appendingPathComponent("docs/site/lab/examples")
    }

    /// Every directory under `docs/site/lab/examples/` that has a page.
    private func pagesOnDisk() throws -> [String] {
        try FileManager.default.contentsOfDirectory(at: examplesRoot(), includingPropertiesForKeys: nil)
            .filter { $0.hasDirectoryPath }
            .filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("v1/index.html").path) }
            .map { $0.lastPathComponent }
            .sorted()
    }

    private func page(_ id: String) throws -> String {
        try String(contentsOf: examplesRoot().appendingPathComponent("\(id)/v1/index.html"), encoding: .utf8)
    }

    private var pageExistsOnDisk: (String) -> Bool {
        { FileManager.default.fileExists(atPath: self.examplesRoot().appendingPathComponent("\($0)/v1/index.html").path) }
    }

    /// The gate as a pure function, so the same test target can prove it
    /// turns red on a bad sample without rebuilding the app for each one.
    private enum Gate {
        static func failures(
            apps: [SDKLabExampleApp],
            pageExists: (String) -> Bool,
            pagesOnDisk: [String],
            interfaceIDs: Set<String>
        ) -> [String] {
            var failures: [String] = []
            var ids: Set<String> = []
            for app in apps {
                if !ids.insert(app.id).inserted { failures.append("\(app.id) is registered twice") }
                if app.interfaces.isEmpty { failures.append("\(app.id) hangs on no interface") }
                for interfaceID in app.interfaces where !interfaceIDs.contains(interfaceID) {
                    failures.append("\(app.id) hangs on \(interfaceID), which is not in the catalogue")
                }
                if !pageExists(app.id) {
                    failures.append("\(app.id) is registered but docs/site/lab/examples/\(app.id)/v1/index.html does not exist")
                }
            }
            for id in pagesOnDisk where !ids.contains(id) {
                failures.append("docs/site/lab/examples/\(id)/v1/index.html exists but is not registered in SDKLabExampleApps.all")
            }
            return failures
        }
    }

    // MARK: - The real registry

    func testEveryRegisteredExampleHasAPageAndEveryPageIsRegistered() throws {
        let failures = Gate.failures(
            apps: SDKLabExampleApps.all,
            pageExists: pageExistsOnDisk,
            pagesOnDisk: try pagesOnDisk(),
            interfaceIDs: Set(SDKLabCatalog.interfaces().map(\.id))
        )
        XCTAssertEqual(failures, [])
        XCTAssertEqual(SDKLabExampleApps.all.count, 9, "two sensor examples plus the seven of batch 1")
    }

    func testEveryExampleHangsOnARealInterfaceAndIsListedUnderIt() {
        let interfaceIDs = Set(SDKLabCatalog.interfaces().map(\.id))
        for app in SDKLabExampleApps.all {
            for interfaceID in app.interfaces {
                XCTAssertTrue(interfaceIDs.contains(interfaceID), "\(app.id) → \(interfaceID)")
                XCTAssertEqual(SDKLabExampleApps.apps(for: interfaceID).filter { $0.id == app.id }.count, 1)
            }
        }
        XCTAssertEqual(SDKLabExampleApps.apps(for: "sensors").map(\.id), ["gyro-charge", "motion-compass"])
        XCTAssertEqual(SDKLabExampleApps.apps(for: "vibrate").map(\.id), ["haptic-metronome"])
        XCTAssertEqual(SDKLabExampleApps.apps(for: "haptic").map(\.id), ["haptic-metronome"])
        XCTAssertEqual(SDKLabExampleApps.apps(for: "captureScreenshot").map(\.id), ["spot-the-bug"])
        XCTAssertEqual(SDKLabExampleApps.apps(for: "clipboard").map(\.id), ["clipboard-relay"])
        XCTAssertEqual(SDKLabExampleApps.apps(for: "pickImage").map(\.id), ["image-compress"])
        XCTAssertEqual(SDKLabExampleApps.apps(for: "getLocation").map(\.id), ["where-am-i"])
        XCTAssertEqual(SDKLabExampleApps.apps(for: "audioLevel").map(\.id), ["sound-meter"])
        XCTAssertEqual(SDKLabExampleApps.apps(for: "fullscreen").map(\.id), ["immersive-reading"])
    }

    func testTheFirstExampleStaysTheOneThePreviewDemoOpensAndNamesAreUnique() {
        XCTAssertEqual(SDKLabExampleApps.all.first?.id, "gyro-charge")
        XCTAssertEqual(Set(SDKLabExampleApps.all.map(\.name)).count, SDKLabExampleApps.all.count)
        XCTAssertTrue(SDKLabExampleApps.all.allSatisfy { !$0.summary.isEmpty })
    }

    func testEachExampleLivesAtTheAddressBuiltFromItsID() {
        for app in SDKLabExampleApps.all {
            XCTAssertEqual(app.url.absoluteString, "https://drel.app/lab/examples/\(app.id)/v1/index.html", app.id)
            XCTAssertTrue(SDKLabBridgeHost.LabSite.isExampleURL(app.url), app.id)
        }
    }

    func testEachPageCarriesTheRegisteredName() throws {
        for app in SDKLabExampleApps.all {
            let html = try page(app.id)
            XCTAssertTrue(html.contains("<title>\(app.name) · Drel SDK 示例</title>"), "\(app.id): title")
            XCTAssertTrue(html.contains("<h1>\(app.name)</h1>"), "\(app.id): heading")
        }
    }

    func testTheSiteBuildChecksEveryExample() throws {
        let script = try String(
            contentsOf: repositoryRoot().appendingPathComponent("tools/build-drel-lab-site.sh"), encoding: .utf8
        )
        guard let start = script.range(of: "for example in "),
              let end = script[start.upperBound...].range(of: "; do") else {
            return XCTFail("tools/build-drel-lab-site.sh no longer lists the examples")
        }
        let listed = Set(
            script[start.upperBound..<end.lowerBound]
                .split(whereSeparator: { $0.isWhitespace || $0 == "\\" })
                .map(String.init)
        )
        XCTAssertEqual(listed, Set(SDKLabExampleApps.all.map(\.id)))
    }

    // MARK: - Bad samples

    func testABadSampleTurnsTheGateRed() throws {
        let apps = SDKLabExampleApps.all
        let onDisk = try pagesOnDisk()
        let interfaceIDs = Set(SDKLabCatalog.interfaces().map(\.id))
        let address = URL(string: "https://drel.app/lab/examples/x/v1/index.html")!

        // A registered example whose page was deleted.
        XCTAssertEqual(
            Gate.failures(apps: apps, pageExists: { $0 != "sound-meter" }, pagesOnDisk: onDisk, interfaceIDs: interfaceIDs),
            ["sound-meter is registered but docs/site/lab/examples/sound-meter/v1/index.html does not exist"]
        )
        // A page on disk that nobody registered.
        XCTAssertEqual(
            Gate.failures(apps: apps, pageExists: { _ in true }, pagesOnDisk: onDisk + ["orphan-demo"], interfaceIDs: interfaceIDs),
            ["docs/site/lab/examples/orphan-demo/v1/index.html exists but is not registered in SDKLabExampleApps.all"]
        )
        // An example that hangs on an interface the catalogue does not have.
        let dangling = SDKLabExampleApp(
            id: "dangling", name: "悬空", summary: "挂在一个不存在的接口上", url: address, interfaces: ["noSuchAction"]
        )
        XCTAssertEqual(
            Gate.failures(apps: apps + [dangling], pageExists: { _ in true }, pagesOnDisk: onDisk + ["dangling"], interfaceIDs: interfaceIDs),
            ["dangling hangs on noSuchAction, which is not in the catalogue"]
        )
        // The same id twice.
        XCTAssertEqual(
            Gate.failures(apps: apps + [apps[0]], pageExists: { _ in true }, pagesOnDisk: onDisk, interfaceIDs: interfaceIDs),
            ["\(apps[0].id) is registered twice"]
        )
        // An example with no interface at all.
        let empty = SDKLabExampleApp(id: "empty", name: "空", summary: "没有接口", url: address, interfaces: [])
        XCTAssertEqual(
            Gate.failures(apps: apps + [empty], pageExists: { _ in true }, pagesOnDisk: onDisk + ["empty"], interfaceIDs: interfaceIDs),
            ["empty hangs on no interface"]
        )
    }
}
