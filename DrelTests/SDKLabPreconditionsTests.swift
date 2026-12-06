import XCTest
import SwiftUI
import WebBridgeKit
@testable import Drel

final class SDKLabPreconditionsTests: XCTestCase {
    private func interfaces() -> [SDKLabInterface] { SDKLabCatalog.interfaces() }

    private func repositoryRoot() -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    private func repositoryFile(_ path: String) throws -> String {
        try String(contentsOf: repositoryRoot().appendingPathComponent(path), encoding: .utf8)
    }

    private func interface(_ id: String) throws -> SDKLabInterface {
        try XCTUnwrap(interfaces().first { $0.id == id }, id)
    }

    // MARK: - The gate

    /// The gate as a pure function, so the same test target can prove it
    /// turns red on a bad table without rebuilding the app for each sample.
    private enum Gate {
        /// `HTMLAppSystemPermissionAdapter.authorizationStatus`
        /// (WebBridgeKit `Sources/Runtime/HTMLAppSystemPermissionAdapter.swift`)
        /// answers `.granted` without asking iOS for exactly these
        /// capabilities; every other one reaches AVFoundation, CoreLocation,
        /// CoreBluetooth or UserNotifications.
        /// `tools/build-drel-lab-preconditions.py --framework` re-derives the
        /// list from the framework source in CI, where `DrelTests` do not run.
        static let capabilitiesIOSNeverPromptsFor: Set<HTMLAppCapability> = [
            .displayStatus, .motion, .clipboard, .fileExport, .fileImport,
            .homeScreen, .share, .photoLibrary,
        ]

        static func permissionsIOSAsksFor(_ action: String) -> Set<String> {
            var capabilities = Set(HTMLAppBridgeCapabilityPolicy.affectedCapabilities(for: action))
            if let capability = HTMLAppBridgeCapabilityPolicy.capability(for: action, body: [:]) {
                capabilities.insert(capability)
            }
            return Set(capabilities.subtracting(capabilitiesIOSNeverPromptsFor).map(\.rawValue))
        }

        /// Every reason the table does not state the truth about `interfaces`.
        static func failures(table: [String: [SDKLabPrecondition]], interfaces: [SDKLabInterface]) -> [String] {
            var failures: [String] = []
            let ids = Set(interfaces.map(\.id))
            let stray = Set(table.keys).subtracting(ids).sorted()
            if !stray.isEmpty { failures.append("the table names interfaces that are gone: \(stray)") }
            for item in interfaces {
                guard let rows = table[item.id] else {
                    failures.append("\(item.id) has no row")
                    continue
                }
                if item.kind == .javascript {
                    let required = permissionsIOSAsksFor(item.id)
                    let declared = Set(rows.filter { $0.kind == .systemPermission }.compactMap(\.value))
                    if declared != required {
                        failures.append("\(item.id): iOS asks for \(required.sorted()), the table declares \(declared.sorted())")
                    }
                }
                for row in rows {
                    if !(2...24).contains(row.title.count) || !(6...160).contains(row.detail.count)
                        || row.title != row.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        || row.detail != row.detail.trimmingCharacters(in: .whitespacesAndNewlines)
                        || row.detail.contains("\n") {
                        failures.append("\(item.id):「\(row.title)」is empty, padded, split across lines or too long")
                    }
                }
            }
            return failures
        }
    }

    func testTheShippedTablePassesTheGate() {
        XCTAssertEqual(Gate.failures(table: SDKLabPreconditions.table, interfaces: interfaces()), [])
    }

    /// Known-bad samples: each one is the mistake the gate exists for.
    func testRemovingADeclarationTurnsTheGateRed() {
        var table = SDKLabPreconditions.table
        table["vibrate"] = nil
        XCTAssertTrue(Gate.failures(table: table, interfaces: interfaces()).contains { $0.contains("vibrate has no row") })

        table = SDKLabPreconditions.table
        table["audioLevel"] = table["audioLevel"]?.filter { $0.kind != .systemPermission }
        XCTAssertTrue(Gate.failures(table: table, interfaces: interfaces()).contains {
            $0.contains("audioLevel") && $0.contains("microphone")
        }, "dropping the microphone declaration must fail")
    }

    func testDeclaringAPromptingInterfaceAsEmptyTurnsTheGateRed() {
        for (id, permission) in [("audioLevel", "microphone"), ("getLocation", "location"), ("bluetooth", "bluetooth"), ("pickImage", "camera")] {
            var table = SDKLabPreconditions.table
            table[id] = []
            XCTAssertTrue(Gate.failures(table: table, interfaces: interfaces()).contains {
                $0.contains(id) && $0.contains(permission)
            }, "\(id) declared empty must fail")
        }
    }

    func testClaimingAPromptTheFrameworkNeverRaisesTurnsTheGateRed() {
        var table = SDKLabPreconditions.table
        table["sensors"] = table["sensors"].map { rows in
            rows + [.systemPermission("motion", "需要运动权限", "框架并不会为陀螺仪请求这项权限。")]
        }
        XCTAssertTrue(Gate.failures(table: table, interfaces: interfaces()).contains {
            $0.contains("sensors") && $0.contains("motion")
        }, "a prompt the framework does not raise must fail too")
    }

    // MARK: - What the detail page and the page receive

    /// An interface without preconditions shows no notice; the ones with a
    /// real condition lead with it.
    func testVerdictsAreTheOnesTheLabDependsOn() throws {
        XCTAssertTrue(try interface("runtime").preconditions.isEmpty)
        XCTAssertTrue(try interface("getCapabilities").preconditions.isEmpty)
        XCTAssertEqual(try interface("sensors").preconditions.first?.kind, .realDevice)
        XCTAssertTrue(try interface("sensors").preconditions.contains { $0.detail.contains("Gyroscope not available") })
        XCTAssertEqual(try interface("audioLevel").preconditions.first?.value, "microphone")
        XCTAssertEqual(try interface("bluetooth").preconditions.first?.value, "1.5.9 (183)")
        XCTAssertEqual(try interface("addToHomeScreen").preconditions.first?.kind, .registeredApp)
        // Every controlled action says it needs the tap; media and read-only
        // entries do not claim one.
        for id in ["haptic", "vibrate", "share", "fullscreen", "clipboard", "getLocation", "addToHomeScreen", "sensors", "audioLevel"] {
            XCTAssertTrue(try interface(id).preconditions.contains { $0.kind == .userGesture }, id)
        }
        for id in ["runtime", "getCapabilities", "pickImage", "pickVideo", "captureScreenshot"] {
            XCTAssertFalse(try interface(id).preconditions.contains { $0.kind == .userGesture }, id)
        }
    }

    /// The host injects the rows with every `prepare` and tells the page that
    /// the detail page draws the notice itself.
    func testHostContextCarriesThePreconditions() throws {
        let dependencies = SDKLabHostContext.Dependencies(
            pushIdentity: { nil }, pushBaseURL: { "https://api.drel.app" }, registeredApps: { [] }
        )
        for item in interfaces() {
            let json = SDKLabHostContext.payload(for: item.id, using: dependencies)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any], item.id)
            XCTAssertEqual(object["preconditionsSurface"] as? String, "native")
            let rows = try XCTUnwrap(object["preconditions"] as? [[String: Any]], item.id)
            XCTAssertEqual(rows.count, item.preconditions.count, item.id)
            for (row, precondition) in zip(rows, item.preconditions) {
                XCTAssertEqual(row["kind"] as? String, precondition.kind.rawValue)
                XCTAssertEqual(row["value"] as? String, precondition.value ?? "")
                XCTAssertEqual(row["title"] as? String, precondition.title)
                XCTAssertEqual(row["detail"] as? String, precondition.detail)
            }
        }
    }

    // MARK: - The native notice

    func testTheWarningIconIsARealLucideAsset() {
        XCTAssertNotNil(UIImage(lucideId: "triangle-alert"), "the callout's icon must exist in the framework catalog")
    }

    private struct RGB {
        private var red: CGFloat
        private var green: CGFloat
        private var blue: CGFloat
        private var alpha: CGFloat

        private init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
            self.red = red
            self.green = green
            self.blue = blue
            self.alpha = alpha
        }

        init(_ color: UIColor, _ traits: UITraitCollection) {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            XCTAssertTrue(color.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha))
            self.red = red
            self.green = green
            self.blue = blue
            self.alpha = alpha
        }

        /// This layer over `below`, as the screen composites it.
        fileprivate func over(_ below: RGB) -> RGB {
            RGB(red: red * alpha + below.red * (1 - alpha),
                green: green * alpha + below.green * (1 - alpha),
                blue: blue * alpha + below.blue * (1 - alpha),
                alpha: 1)
        }

        fileprivate var luminance: CGFloat {
            func linear(_ channel: CGFloat) -> CGFloat {
                channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }
    }

    /// WCAG contrast of `foreground` against `tint` composited over the
    /// screen background, the way the callout is actually drawn.
    private func contrast(_ foreground: UIColor, onTint tint: UIColor, _ traits: UITraitCollection) -> CGFloat {
        let base = RGB(tint, traits).over(RGB(ThemeTokens.Color.background, traits))
        let ink = RGB(foreground, traits).over(base)
        return (max(ink.luminance, base.luminance) + 0.05) / (min(ink.luminance, base.luminance) + 0.05)
    }

    /// Body text and the icon need 4.5:1 (WCAG AA) in each appearance,
    /// measured against the tint composited over the screen background. The
    /// accent bar is decoration and is deliberately left out: the `warning`
    /// hue is only 2.9:1 on `warningSoft` in light mode.
    func testCalloutTextKeepsAAContrastInBothAppearances() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            let name = style == .dark ? "dark" : "light"
            let text = contrast(SDKLabPreconditionCallout.textUIColor, onTint: ThemeTokens.Color.warningSoft, traits)
            XCTAssertGreaterThanOrEqual(text, 4.5, "\(name) text contrast is \(text)")
        }
    }

    // MARK: - The page and the published docs

    private struct Mirror: Decodable {
        struct Entry: Decodable {
            struct Row: Decodable {
                var kind: String
                var value: String?
                var title: String
                var detail: String
            }
            var id: String
            var name: String
            var preconditions: [Row]
        }
        var schemaVersion: Int
        var interfaces: [Entry]
    }

    private func fingerprint(_ row: SDKLabPrecondition) -> String {
        "\(row.kind.rawValue)|\(row.value ?? "")|\(row.title)|\(row.detail)"
    }

    /// The generator HTML-escapes the copy it writes into the guide.
    private func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// `docs/site/lab/v1/preconditions.json` is what the docs, the skill and
    /// `skills.json` are generated from. It is read from the checkout, so the
    /// test fails when the generated copy was not refreshed after an edit.
    func testPublishedMirrorMatchesTheSwiftTable() throws {
        let data = try Data(contentsOf: repositoryRoot().appendingPathComponent("docs/site/lab/v1/preconditions.json"))
        let mirror = try JSONDecoder().decode(Mirror.self, from: data)
        XCTAssertEqual(mirror.schemaVersion, 1)
        XCTAssertEqual(mirror.interfaces.map(\.id), interfaces().map(\.id))
        for (entry, item) in zip(mirror.interfaces, interfaces()) {
            XCTAssertEqual(entry.name, item.name, entry.id)
            let published = entry.preconditions.map { "\($0.kind)|\($0.value ?? "")|\($0.title)|\($0.detail)" }
            XCTAssertEqual(published, item.preconditions.map(fingerprint), entry.id)
        }
    }

    /// The lab page keeps its renderer, and the Chinese developer guide
    /// carries every row's words.
    func testLabPageAndDocsCarryThePreconditions() throws {
        let page = try repositoryFile("docs/site/lab/v1/index.html")
        XCTAssertTrue(page.contains("function renderPreconditions("))
        XCTAssertTrue(page.contains("renderPreconditions(context.preconditions)"))
        let guide = try repositoryFile("docs/site/docs/zh/index.html")
        XCTAssertTrue(guide.contains("使用前须知"))
        for item in interfaces() {
            for row in item.preconditions {
                XCTAssertTrue(guide.contains(escaped(row.detail)),
                              "\(item.id): the guide lost「\(row.title)」; run tools/build-drel-lab-preconditions.py")
            }
        }
        XCTAssertTrue(try repositoryFile("skills/drel-app-development/SKILL.md").contains("Preconditions"))
    }
}
