import XCTest
import WebBridgeKit
@testable import Drel

/// The lab must send a parameter in the type its contract declares. Build
/// 182 sent `maxDimension` as the string `"0"` because a parameter with an
/// option list was treated as a string enumeration.
final class SDKLabParameterContractTests: XCTestCase {
    private func interface(_ id: String) throws -> SDKLabInterface {
        try XCTUnwrap(SDKLabCatalog.interfaces().first { $0.id == id }, id)
    }

    private func parameter(_ name: String, of interface: SDKLabInterface) throws -> SDKLabInterface.Parameter {
        try XCTUnwrap(interface.parameters.first { $0.name == name }, "\(interface.id).\(name)")
    }

    private func sample(_ interface: SDKLabInterface) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(interface.sampleParametersJSON.utf8)) as? [String: Any], interface.id)
    }

    /// An option list made of numbers is a number with a fixed set of
    /// allowed values, never a string enumeration: the handler validates
    /// `maxDimension` as a number (`WebCaptureHandler.parse`).
    func testNumericEnumerationParametersLeaveAsNumbers() throws {
        for (id, expected) in [("captureScreenshot", 0), ("pickImage", 1920)] {
            let entry = try interface(id)
            let maxDimension = try parameter("maxDimension", of: entry)
            XCTAssertEqual(maxDimension.type, "integer", id)
            XCTAssertEqual(maxDimension.options, ["0", "1280", "1920", "2560"], id)
            let value = try sample(entry)["maxDimension"]
            let number = try XCTUnwrap(value as? NSNumber, id)
            XCTAssertTrue(CFGetTypeID(number) != CFBooleanGetTypeID(), "\(id).maxDimension must not be a boolean")
            XCTAssertEqual(number.intValue, expected, "\(id).maxDimension must leave as a number, got \(String(describing: value))")
            XCTAssertFalse(entry.sampleParametersJSON.contains("\"maxDimension\":\""), id)
        }
    }

    /// The guard itself: any parameter whose options all read as numbers has
    /// to be declared numeric, so it cannot slip back to a string enumeration.
    func testEveryNumericLookingEnumerationIsDeclaredNumeric() {
        for entry in SDKLabCatalog.interfaces() {
            for item in entry.parameters {
                guard let options = item.options, options.allSatisfy({ Int($0) != nil }) else { continue }
                XCTAssertTrue(["integer", "number"].contains(item.type),
                              "\(entry.id).\(item.name) offers numbers \(options) but is typed \(item.type), so it would leave as a string")
            }
        }
    }

    /// Every option of a numeric enumeration is still offered in the form and
    /// in the contract Schema, as numbers.
    func testNumericEnumerationSchemaDeclaresNumericOptions() throws {
        for id in ["captureScreenshot", "pickImage"] {
            let entry = try interface(id)
            let schema = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(SDKLabSchema.text(for: entry).utf8)) as? [String: Any], id)
            let definitions = try XCTUnwrap(schema["$defs"] as? [String: Any], id)
            let input = try XCTUnwrap(definitions["Input"] as? [String: Any], id)
            let properties = try XCTUnwrap(input["properties"] as? [String: Any], id)
            let maxDimension = try XCTUnwrap(properties["maxDimension"] as? [String: Any], id)
            XCTAssertEqual(maxDimension["type"] as? String, "integer", id)
            XCTAssertEqual((maxDimension["enum"] as? [NSNumber])?.map(\.intValue), [0, 1280, 1920, 2560], id)
        }
    }

    /// The default numbers a developer sees in the 入参 card are the same
    /// shortest numbers the page sends.
    func testSampleParametersUseTheShortestNumberForm() throws {
        let sensors = try interface("sensors").sampleParametersJSON
        XCTAssertTrue(sensors.contains("\"interval\":0.1"), sensors)
        XCTAssertFalse(sensors.contains("0.10000000000000001"), sensors)
        let capture = try interface("captureScreenshot").sampleParametersJSON
        XCTAssertTrue(capture.contains("\"quality\":1"), capture)
        XCTAssertTrue(capture.contains("\"maxDimension\":0"), capture)
    }

    /// A number parameter keeps its type for every entry (the existing
    /// `SDKLabVerdictTests` check, restated for the numeric options).
    func testSampleValuesMatchEveryDeclaredType() throws {
        for entry in SDKLabCatalog.interfaces() {
            let object = try sample(entry)
            for item in entry.parameters where object[item.name] != nil {
                let value = object[item.name]!
                switch item.type {
                case "boolean":
                    XCTAssertTrue(value is Bool, "\(entry.id).\(item.name)")
                case "integer", "number":
                    let number = value as? NSNumber
                    XCTAssertNotNil(number, "\(entry.id).\(item.name) must be a number, got \(type(of: value))")
                    XCTAssertTrue(number.map { CFGetTypeID($0) != CFBooleanGetTypeID() } ?? false, "\(entry.id).\(item.name)")
                default: break
                }
            }
        }
    }
}

/// 入参 / 出参 show the shortest number that reads back to the same Double.
final class SDKLabJSONNumberFormatTests: XCTestCase {
    private func normalized(_ json: String) -> String { SDKLabJSONNumberFormat.shortestRoundTrip(json) }

    /// Every number of a JSON document, in document order.
    private func numbers(_ json: String) throws -> [Double] {
        func flatten(_ value: Any) -> [Double] {
            if let array = value as? [Any] { return array.flatMap(flatten) }
            if let dictionary = value as? [String: Any] {
                return dictionary.sorted { $0.key < $1.key }.flatMap { flatten($0.value) }
            }
            return (value as? NSNumber).map { [$0.doubleValue] } ?? []
        }
        return flatten(try JSONSerialization.jsonObject(with: Data(json.utf8)))
    }

    func testDoublesTakeTheirShortestRoundTripForm() {
        XCTAssertEqual(normalized(#"{"interval":0.10000000000000001,"count":1920}"#), #"{"interval":0.1,"count":1920}"#)
        // 0.1 + 0.2 is a different Double from 0.3: its 17-digit text already
        // is the shortest text that reads back to it, so it stays.
        XCTAssertEqual(
            normalized(#"{"sum":0.30000000000000004,"ratio":-0.10000000000000001,"tiny":1.0000000000000001e-05}"#),
            #"{"sum":0.30000000000000004,"ratio":-0.1,"tiny":1e-05}"#
        )
    }

    func testStringsKeysAndLargeIntegersKeepTheirText() {
        let json = #"{"u":"https://x.example/a?n=0.10000000000000001","v":"1920","k0.10000000000000001":"0.1","esc":"a\"b0.1","n":0.10000000000000001,"big":9007199254740993,"huge":123456789012345678901234567890,"neg":-1920}"#
        XCTAssertEqual(normalized(json), json.replacingOccurrences(of: "0.10000000000000001,\"big\"", with: "0.1,\"big\""))
    }

    func testExponentNegativeAndIntegralFormsStayValidJson() throws {
        let json = #"{"a":1e+21,"b":-1.5E+300,"c":1e-07,"d":-0.0,"e":2.0,"f":[1.0e2,-3.5e-3],"g":{"h":0.10000000000000001}}"#
        let output = normalized(json)
        XCTAssertEqual(try numbers(json).map(\.bitPattern), try numbers(output).map(\.bitPattern))
        XCTAssertFalse(output.contains("0.10000000000000001"))
        XCTAssertTrue(output.contains(#""h":0.1"#), output)
        XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(output.utf8)))
    }

    /// The rewrite is lossless: every number of the output parses to exactly
    /// the Double the input parsed to, bit for bit.
    func testEveryRewrittenNumberParsesToTheSameDouble() throws {
        // (-0.0 is checked as text elsewhere: JSONSerialization itself drops its sign.)
        let values: [Double] = [0.1, 0.2, 0.3, 1 / 3, 2 / 3, 1e-5, 1e21, 1e22, -1.5e-7, 123456.789, 3.141592653589793, 5e-324, 1.7976931348623157e+308]
        let input = "[" + values.map { "\($0)" }.joined(separator: ",") + "]"
        let serialized = String(decoding: try JSONSerialization.data(withJSONObject: try JSONSerialization.jsonObject(with: Data(input.utf8))), as: UTF8.self)
        let output = normalized(serialized)
        XCTAssertEqual(try numbers(serialized).map(\.bitPattern), values.map(\.bitPattern))
        XCTAssertEqual(try numbers(output).map(\.bitPattern), values.map(\.bitPattern))
    }

    func testStringsEmptyInputAndBrokenDocumentsKeepTheirShape() {
        for text in ["", "[0.1,", "{\":\"0.1\"}", "{\"k0.10000000000000001\":0.10000000000000001}"] {
            var expected = text
            if text.hasPrefix("{\"k") { expected = "{\"k0.10000000000000001\":0.1}" }
            XCTAssertEqual(normalized(text), expected, text)
        }
        // A document cut mid-number keeps its end; the number is still shortest.
        XCTAssertEqual(normalized("{\"a\":0.10000000000000001"), "{\"a\":0.1")
        XCTAssertEqual(normalized("{\"a\":0.1000000000000000"), "{\"a\":0.1")
        XCTAssertEqual(normalized("{\"a\":-0.0}"), "{\"a\":-0.0}")
    }

    /// Text that is not JSON never reaches the number formatter: `sanitize`
    /// only hands it the output of a successful JSON round trip.
    func testSanitizeLeavesTextThatIsNotJsonAlone() {
        XCTAssertEqual(SDKLabSanitizer.sanitize("abc 0.10000000000000001"), "abc 0.10000000000000001")
    }

    /// The pipeline the cards and the copy buttons read from: secrets are
    /// redacted and numbers are shortest in one pass.
    func testSanitizedPayloadCarriesShortestNumbers() {
        let raw = #"{"interval":0.10000000000000001,"token":"abc123","count":1920,"nested":{"ratio":-0.10000000000000001,"sum":0.30000000000000004,"maxDimension":"0"}}"#
        XCTAssertEqual(
            SDKLabSanitizer.sanitize(raw),
            #"{"count":1920,"interval":0.1,"nested":{"maxDimension":"0","ratio":-0.1,"sum":0.30000000000000004},"token":"[redacted]"}"#
        )
        XCTAssertEqual(SDKLabPayloadLimiter().process(raw).payload, SDKLabSanitizer.sanitize(raw))
    }
}

/// What a test's host step saw: a class, because the presenter is a
/// `@Sendable` closure and must not capture a mutable local.
private final class HostStepProbe: @unchecked Sendable {
    var targets: [HTMLAppHomeScreenTarget] = []
}

/// The demo steps the lab page cannot make itself.
@MainActor
final class SDKLabHostStepTests: XCTestCase {
    private let startURL = "https://drel.app/lab-test/v1/index.html"

    private func manifest(_ id: String = "dev.drel.lab-test") -> HTMLAppManifest {
        HTMLAppManifest(
            appID: id, name: "Lab Test App", startURL: startURL,
            allowedOrigins: ["https://drel.app"], capabilities: [],
            routes: ["/lab-test/v1/index.html"],
            cache: HTMLAppCachePolicy(strategy: .networkOnly, version: "7", persistent: false)
        )
    }

    private func app(_ id: String = "dev.drel.lab-test") -> SDKLabHostContext.App {
        SDKLabHostContext.App(manifest: manifest(id))
    }

    /// An app that is already on the grid comes last, so the first tap adds.
    func testCandidatesPutAppsNotOnTheGridFirst() {
        let apps = [app("a"), app("b"), app("c")]
        XCTAssertEqual(
            SDKLabAddToHomeScreenDemo.ordered(apps, isOnGrid: { ["a", "c"].contains($0) }).map(\.id),
            ["b", "a", "c"]
        )
    }

    /// The card answers exactly what the Bridge handler answers for the same
    /// app page, after the host's own context provider and presenter ran.
    func testAddToHomeScreenAnswersWhatTheBridgeAnswers() async throws {
        let startURL = self.startURL
        let target = HTMLAppHomeScreenTarget(
            manifest: manifest(), documentURL: try XCTUnwrap(URL(string: startURL)), origin: "https://drel.app"
        )
        let probe = HostStepProbe()
        for (result, expected) in [(HTMLAppHomeScreenResult.added, "added"), (.alreadyPresent, "alreadyPresent")] {
            let dependencies = SDKLabAddToHomeScreenDemo.Dependencies(
                context: { url, origin in
                    XCTAssertEqual(url.absoluteString, startURL)
                    XCTAssertEqual(origin, "https://drel.app")
                    return target
                },
                present: { probe.targets.append($0); return result }
            )
            let payload = try await SDKLabAddToHomeScreenDemo.payload(
                reason: "以后更快打开这个应用", app: app(), using: dependencies
            )
            XCTAssertEqual(probe.targets.last, target)
            XCTAssertEqual(payload["action"] as? String, "addToHomeScreen")
            XCTAssertEqual(payload["appId"] as? String, "dev.drel.lab-test")
            XCTAssertEqual(payload["name"] as? String, "Lab Test App")
            XCTAssertEqual(payload["version"] as? String, manifest().effectiveOfflineCache.version)
            XCTAssertEqual(payload["result"] as? String, expected)
        }
    }

    /// An empty reason and an app the host does not own are refused the way
    /// the Bridge refuses them, and nothing is presented.
    func testAddToHomeScreenRefusesAnEmptyReasonAndAnUnregisteredApp() async {
        let probe = HostStepProbe()
        let dependencies = SDKLabAddToHomeScreenDemo.Dependencies(
            context: { _, _ in nil },
            present: { target in probe.targets.append(target); return .added }
        )
        for (reason, message) in [("  ", "Invalid parameters: reason is required"), ("r", "当前应用未注册，不能添加到主页")] {
            do {
                _ = try await SDKLabAddToHomeScreenDemo.payload(reason: reason, app: app(), using: dependencies)
                XCTFail("\"\(reason)\" must be refused")
            } catch {
                XCTAssertEqual(error.localizedDescription, message)
            }
        }
        XCTAssertTrue(probe.targets.isEmpty)
    }

    /// `onAppear` can ask for the live capabilities before the online page
    /// reported `ready` (a slow network). That used to latch the "waiting"
    /// flag, so the refresh after `ready` was skipped and 版本与支持 kept the
    /// catalogue's shipped verdict for the rest of the session.
    func testACapabilityRefreshAskedBeforeThePageIsReadyStillRunsAfterReady() async throws {
        let viewModel = SDKLabViewModel()
        viewModel.refreshCapabilities()
        let deadline = Date().addingTimeInterval(45)
        var answered = false
        while Date() < deadline {
            answered = viewModel.logs.contains { $0.action == "getCapabilities" && $0.direction == .response }
            if answered { break }
            try await Task.sleep(nanoseconds: 300_000_000)
        }
        XCTAssertTrue(answered, "getCapabilities must be asked once the page is ready")
        XCTAssertFalse(viewModel.availability.isEmpty, "the live verdicts must reach 版本与支持")
    }
}
