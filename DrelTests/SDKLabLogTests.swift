import CryptoKit
import XCTest
import WebKit
import WebBridgeKit
@testable import Drel

final class SDKLabLogTests: XCTestCase {
    private func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func testPayloadUnderLimitIsSanitizedButNotTruncated() {
        let raw = #"{"name":"share","token":"abc123","count":2}"#
        let output = SDKLabPayloadLimiter().process(raw)
        XCTAssertFalse(output.truncated)
        XCTAssertEqual(output.originalBytes, raw.utf8.count)
        XCTAssertEqual(output.sha256, sha256(raw))
        XCTAssertTrue(output.payload.contains("\"token\":\"[redacted]\""))
        XCTAssertTrue(output.payload.contains("\"name\":\"share\""))
        XCTAssertTrue(output.payload.contains("\"count\":2"))
    }

    func testExactLimitIsNotTruncatedAndOneByteOverIs() {
        let limit = SDKLabPayloadLimiter.defaultLimit
        let exactly = String(repeating: "a", count: limit)
        XCTAssertFalse(SDKLabPayloadLimiter().process(exactly).truncated)
        let over = exactly + "b"
        let output = SDKLabPayloadLimiter().process(over)
        XCTAssertTrue(output.truncated)
        XCTAssertEqual(output.originalBytes, limit + 1)
        XCTAssertTrue(output.payload.hasPrefix("…") == false)
        XCTAssertTrue(output.payload.contains("…[省略 1 字节]…"))
    }

    func testOversizedPayloadKeepsHeadAndTailWithinBudget() {
        let raw = String(repeating: "x", count: 40 * 1024)
        let output = SDKLabPayloadLimiter(limitBytes: 16 * 1024).process(raw)
        XCTAssertTrue(output.truncated)
        XCTAssertEqual(output.originalBytes, 40 * 1024)
        XCTAssertEqual(output.sha256, sha256(raw))
        XCTAssertTrue(output.payload.contains("…[省略 \(40 * 1024 - 16 * 1024) 字节]…"))
        XCTAssertLessThanOrEqual(output.payload.utf8.count, 16 * 1024 + 64)
    }

    func testLimitIsClampedToTheSupportedRange() {
        XCTAssertEqual(SDKLabPayloadLimiter(limitBytes: 1).limitBytes, 4 * 1024)
        XCTAssertEqual(SDKLabPayloadLimiter(limitBytes: 10_000_000).limitBytes, 64 * 1024)
        XCTAssertEqual(SDKLabPayloadLimiter(limitBytes: 8 * 1024).limitBytes, 8 * 1024)
    }

    func testBase64DataURLsAndLongUnbrokenRunsAreCompacted() {
        let base64 = String(repeating: "QUJD", count: 600)
        let dataURL = "data:image/png;base64,\(base64)"
        let compacted = SDKLabSanitizer.compact(dataURL)
        XCTAssertTrue(compacted.hasPrefix("data:image/png;base64,QUJDQUJD"))
        XCTAssertTrue(compacted.contains("…[省略 \(base64.utf8.count - 64) 字节]"))
        XCTAssertLessThan(compacted.utf8.count, 200)

        let run = "blob:" + String(repeating: "z", count: 3000) + ":end"
        let compactedRun = SDKLabSanitizer.compact(run)
        XCTAssertTrue(compactedRun.hasPrefix("blob:zzzz"))
        XCTAssertTrue(compactedRun.hasSuffix(":end"))
        XCTAssertTrue(compactedRun.contains("…[省略 \(3000 - 64) 字节]"))

        XCTAssertEqual(SDKLabSanitizer.compact("short token-like value stays"), "short token-like value stays")
    }

    func testSensitiveKeysAndGrantURLsAreRedacted() {
        let raw = [
            #"{"api_key":"k1","ACCESS_TOKEN":"t1","password":"p1","Authorization":"Bearer x","#,
            #""cookie":"c1","nested":{"clientSecret":"s1","pageKey":"page-1"},"grant":"https://p-abc.vot.example:8443/__grant?t=a.b&x=1"}"#
        ].joined()
        let sanitized = SDKLabSanitizer.sanitize(raw)
        for secret in ["k1", "t1", "p1", "Bearer x", "c1", "s1", "page-1"] {
            XCTAssertFalse(sanitized.contains("\"\(secret)\""), "\(secret) must be redacted")
        }
        XCTAssertTrue(sanitized.contains("\"api_key\":\"[redacted]\""))
        XCTAssertTrue(sanitized.contains("\"ACCESS_TOKEN\":\"[redacted]\""))
        XCTAssertTrue(sanitized.contains("\"password\":\"[redacted]\""))
        XCTAssertTrue(sanitized.contains("\"Authorization\":\"[redacted]\""))
        XCTAssertTrue(sanitized.contains("\"cookie\":\"[redacted]\""))
        XCTAssertTrue(sanitized.contains("\"clientSecret\":\"[redacted]\""))
        XCTAssertEqual(
            SDKLabSanitizer.compact("https://p-abc.vot.example:8443/__grant?t=a.b&x=1"),
            "https://p-abc.vot.example:8443/__grant?[query omitted]")
        XCTAssertEqual(
            SDKLabSanitizer.compact("https://p-abc.vot.example:8443/__grant"),
            "https://p-abc.vot.example:8443/__grant")
        XCTAssertEqual(SDKLabSanitizer.compact("https://vot.example/api/assets/1/open"), "https://vot.example/api/assets/1/open")
    }

    func testPlainTextSecretsAreRedactedWithoutJSON() {
        let sanitized = SDKLabSanitizer.sanitize("token: \"abc\"\npassword=\"p\" not json")
        XCTAssertTrue(sanitized.contains("[redacted]"))
        XCTAssertFalse(sanitized.contains("abc"))
    }

    func testStoreKeepsOnlyTheMostRecentEntriesAndHashesOriginals() {
        let store = SDKLabLogStore(defaults: UserDefaults(suiteName: "SDKLabLogTests.\(UUID().uuidString)")!)
        for index in 0..<SDKLabLogStore.maxEntries + 5 {
            store.add(action: "a\(index)", direction: .request, status: "等待响应", rawPayload: "{\"i\":\(index)}")
        }
        XCTAssertEqual(store.entries.count, SDKLabLogStore.maxEntries)
        XCTAssertEqual(store.entries.first?.action, "a5")
        XCTAssertEqual(store.entries.last?.action, "a\(SDKLabLogStore.maxEntries + 4)")
        XCTAssertEqual(store.entries.last?.sha256, sha256("{\"i\":\(SDKLabLogStore.maxEntries + 4)}"))
        XCTAssertEqual(store.entries.last?.direction, .request)
        store.clear()
        XCTAssertTrue(store.entries.isEmpty)
    }

    func testStoreLimitDefaultsTo16KBPersistsAndClamps() {
        let defaults = UserDefaults(suiteName: "SDKLabLogTests.limit.\(UUID().uuidString)")!
        let store = SDKLabLogStore(defaults: defaults)
        XCTAssertEqual(store.limitBytes, 16 * 1024)
        store.limitBytes = 8 * 1024
        XCTAssertEqual(SDKLabLogStore(defaults: defaults).limitBytes, 8 * 1024)
        store.limitBytes = 1
        XCTAssertEqual(store.limitBytes, 4 * 1024)
        let report = try? store.report(appVersion: "1.0", build: "1", sdkVersion: "1.0", message: nil)
        XCTAssertEqual(report?["appVersion"] as? String, "1.0")
        XCTAssertEqual((report?["entries"] as? [[String: Any]])?.count, 0)
    }

    func testAvailabilityParsingReadsActionsObject() {
        let result: [String: Any] = ["success": true, "data": ["actions": [
            "pickImage": ["supported": true, "declared": true, "capability": "photoLibrary", "protocol": "1"],
            "camera": ["supported": false, "declared": false]
        ]]]
        let parsed = SDKLabCatalog.availability(fromResult: result)
        XCTAssertEqual(parsed.count, 2)
        XCTAssertTrue(parsed["pickImage"]?.isAvailable == true)
        XCTAssertEqual(parsed["pickImage"]?.reason, "可用 · photoLibrary")
        XCTAssertEqual(parsed["camera"]?.reason, "当前页面未声明该能力")
        XCTAssertTrue(SDKLabCatalog.availability(fromResult: ["data": "oops"]).isEmpty)
    }

    func testUsageTextCarriesTheRunningVersions() throws {
        let share = try XCTUnwrap(SDKLabCatalog.interfaces().first { $0.id == "share" })
        let version = SDKLabVersion(appVersion: "1.5.8", build: "175", sdkVersion: "1.0")
        let usage = share.usageText(version: version)
        XCTAssertTrue(usage.contains("BarkBridge.callNative('share'"))
        XCTAssertTrue(usage.contains("sdk=1.0 app=1.5.8(175)"))
        XCTAssertEqual(try XCTUnwrap(version.skillURL(id: "share")).absoluteString, "https://drel.app/skills/share?v=1.0")
        XCTAssertEqual(try XCTUnwrap(version.skillIndexURL(latest: true)).absoluteString, "https://drel.app/skills?v=latest")
    }

    func testRemoteSkillIndexDecodesListOrWrappedList() {
        let list = try? SDKLabRemoteSkills.decode(Data("[{\"id\":\"share\",\"name\":\"分享\",\"version\":\"1.0\",\"summary\":\"s\",\"docUrl\":\"https://drel.app/skills/share\",\"install\":\"npx skills add x\"}]".utf8))
        XCTAssertEqual(list?.first?.id, "share")
        XCTAssertEqual(list?.first?.docUrl, "https://drel.app/skills/share")
        let wrapped = try? SDKLabRemoteSkills.decode(Data("{\"skills\":[{\"id\":\"clipboard\",\"name\":\"剪贴板\",\"url\":\"https://drel.app/skills/clipboard\"}]}".utf8))
        XCTAssertEqual(wrapped?.count, 1)
        XCTAssertEqual(wrapped?.first?.docUrl, "https://drel.app/skills/clipboard")
        let empty = (try? SDKLabRemoteSkills.decode(Data("{\"ok\":true}".utf8))) ?? []
        XCTAssertEqual(empty.count, 0)
    }
}

@MainActor
final class SDKLabBridgeHostTests: XCTestCase {
    /// The hidden page must load, report ready and answer a read-only call
    /// through the real bridge — this is the chain the lab depends on.
    func testHostLoadsPageAndAnswersGetCapabilities() async {
        let host = SDKLabBridgeHost()
        defer { host.onEvent = nil }
        let ready = expectation(description: "page ready")
        host.onEvent = { event in
            if event.kind == .ready { ready.fulfill() }
        }
        await fulfillment(of: [ready], timeout: 20)
        guard host.isReady else { return XCTFail("Lab page not ready") }

        // Enter JavaScript after the ready callback has unwound. Observe the
        // request before dispatch so a synchronous response cannot be missed.
        let invoked = expectation(description: "callNow executed")
        let requested = expectation(description: "getCapabilities requested")
        let answered = expectation(description: "getCapabilities answered")
        host.onEvent = { event in
            guard event.action == "getCapabilities" else { return }
            switch event.kind {
            case .request: requested.fulfill()
            case .response: answered.fulfill()
            case .error:
                XCTFail("getCapabilities returned a bridge error")
                answered.fulfill()
            case .ready: break
            }
        }
        let script = """
        (() => {
            if (typeof window.drelLab?.callNow !== 'function') throw Error('callNow unavailable');
            if (typeof window.BarkBridge?.callNative !== 'function') throw Error('callNative unavailable');
            window.drelLab.callNow('getCapabilities', '{}');
            return true;
        })()
        """
        host.webView.evaluateJavaScript(script) { result, error in
            XCTAssertNil(error)
            XCTAssertEqual(result as? Bool, true)
            invoked.fulfill()
        }
        await fulfillment(of: [invoked, requested, answered], timeout: 20)
        // The site serves `/lab/v1/` itself (no `sdk-lab.html` redirect any
        // more), so assert on the lab address rather than a file name.
        XCTAssertTrue(SDKLabBridgeHost.LabSite.isLabURL(host.webView.url),
                      "lab page loaded: \(host.webView.url?.absoluteString ?? "nil")")
    }

    /// The lab page is a Drel web container: it must carry the same
    /// `window.DrelRuntime` bootstrap and user agent as every other container,
    /// otherwise the `runtime` entry's button reads an empty object (build 177).
    func testHostInstallsTheRuntimeContract() {
        let host = SDKLabBridgeHost()
        let configuration = host.webView.configuration
        XCTAssertTrue(configuration.userContentController.userScripts.contains {
            $0.injectionTime == .atDocumentStart && $0.source.contains("'DrelRuntime'")
        }, "the lab page must get window.DrelRuntime")
        XCTAssertTrue(configuration.applicationNameForUserAgent?.contains("Drel/") == true,
                      "the lab page must see the Drel user agent")
    }

    // MARK: - Navigation out of the lab page

    private func policy(_ urlString: String) -> (policy: WKNavigationActionPolicy, opensExternally: Bool) {
        SDKLabBridgeHost.LabSite.navigationPolicy(for: URL(string: urlString))
    }

    /// The lab's own pages load in place; nothing else is loaded by the web
    /// view.
    func testLabPagesLoadInPlaceAndForeignPagesDoNot() {
        XCTAssertEqual(policy("https://drel.app/lab/v1/").policy, .allow)
        XCTAssertFalse(policy("https://drel.app/lab/v1/").opensExternally)
        XCTAssertEqual(policy("https://drel.app/lab/examples/gyro-charge/v1/index.html").policy, .allow)

        let foreign = policy("https://evil.example/lab/v1/")
        XCTAssertEqual(foreign.policy, .cancel)
        XCTAssertFalse(foreign.opensExternally, "a foreign page is simply not loaded")
        let lookalike = policy("https://drel.app.evil.example/lab/v1/")
        XCTAssertEqual(lookalike.policy, .cancel)
        XCTAssertFalse(lookalike.opensExternally)
    }

    /// `route` / `app-link` / `offline` open a registered app with
    /// `drel://app?app_id=…`. The web view must hand that to the system —
    /// Drel receives it in `application(_:open:)` and runs the registered-app
    /// check — instead of cancelling it (which is what happened first: the
    /// button did nothing).
    func testDrelAppLinkIsHandedToTheSystemNotLoaded() {
        let verdict = policy("drel://app?app_id=dev.drel.action-demo&route=%2F")
        XCTAssertEqual(verdict.policy, .cancel, "the web view never loads a custom scheme")
        XCTAssertTrue(verdict.opensExternally, "a drel://app link goes to UIApplication")
    }

    /// Only `drel://app` leaves the page. Other `drel` hosts, look-alike
    /// schemes, credentials in the URL and other custom schemes are cancelled
    /// without opening anything.
    func testOnlyTheDrelAppLinkLeavesThePage() {
        for urlString in [
            "drel://open?url=https%3A%2F%2Fevil.example",
            "drel://self-hosted-push?x=1",
            "drels://app?app_id=x",
            "DRELX://app?app_id=x",
            "drel://evil.example?app_id=x",
            "drel://app.evil.example?app_id=x",
            "itms-apps://apps.apple.com/app/id123",
            "tel:+8613800000000",
            "javascript:alert(1)",
            "about:blank",
            ""
        ] {
            let verdict = policy(urlString)
            XCTAssertEqual(verdict.policy, .cancel, urlString)
            XCTAssertFalse(verdict.opensExternally, "\(urlString) must not be opened")
        }
        XCTAssertFalse(SDKLabBridgeHost.LabSite.navigationPolicy(for: nil).opensExternally)
    }
}

@MainActor
final class SDKLabVerdictTests: XCTestCase {
    /// The host rejects an action it does not enable before the handler runs
    /// (`WebBridgeResponse.error(code: 403, "Action is not enabled by the host
    /// policy")`). The user must read that as a version/build limit.
    func testHostPolicyRejectionReadsAsVersionLimit() {
        let payload = #"{"error":"Action is not enabled by the host policy","code":403}"#
        XCTAssertEqual(SDKLabViewModel.verdict(forError: payload), "当前 Drel 版本或构建未开放这项能力")
    }

    func testUnknownActionReadsAsUnsupportedVersion() {
        let payload = #"{"error":"Unsupported action: pickImage","code":404}"#
        XCTAssertEqual(SDKLabViewModel.verdict(forError: payload), "当前 Drel 版本不认识这个动作")
    }

    func testGestureAndPermissionRejectionsKeepTheirOwnMeaning() {
        XCTAssertTrue(SDKLabViewModel.verdict(forError: #"{"error":"gesture required"}"#).contains("点一下"))
        XCTAssertEqual(SDKLabViewModel.verdict(forError: #"{"error":"permission denied"}"#), "权限未授予")
    }

    /// The catalogue is what the directory renders; every JS entry needs a
    /// demo, a shipped support verdict, or both to be useful in the lab.
    func testCatalogueEntriesAreWellFormed() throws {
        let interfaces = SDKLabCatalog.interfaces()
        XCTAssertGreaterThanOrEqual(interfaces.count, 20)
        XCTAssertEqual(Set(interfaces.map(\.id)).count, interfaces.count, "ids are unique")
        for interface in interfaces {
            XCTAssertFalse(interface.usage.isEmpty, interface.id)
            XCTAssertFalse(interface.outputParameters.isEmpty, interface.id)
            XCTAssertFalse(interface.parameters.filter(\.required).contains { $0.options != nil && ($0.options?.isEmpty ?? true) })
        }
        // A default tap must already satisfy the host's validation: every
        // required parameter of an entry that has a button needs a default
        // value, or an option list whose first entry is the default. On 177
        // `addToHomeScreen` was tapped as shipped and the host answered
        // "reason is required".
        for interface in interfaces where interface.demo != nil {
            for parameter in interface.parameters where parameter.required {
                let hasDefault = parameter.defaultValue?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                let hasOptions = parameter.options?.isEmpty == false
                XCTAssertTrue(hasDefault || hasOptions,
                              "\(interface.id).\(parameter.name) is required but has no default value")
            }
        }
        // The share handler requires text and url together; the catalogue
        // used to show text alone, so the button failed on every default tap.
        let share = try XCTUnwrap(interfaces.first { $0.id == "share" })
        XCTAssertEqual(Set(share.parameters.filter(\.required).map(\.name)), ["text", "url"],
                       "the host requires both text and url")
        XCTAssertTrue(share.usage.contains("url: 'https://drel.app/'"), share.usage)
        // The host only knows highest / p1080 / p720 (WebVideoTranscodeOptions
        // .Preset); the catalogue offered 1080p / 720p, which it rejects.
        let pickVideo = try XCTUnwrap(interfaces.first { $0.id == "pickVideo" })
        let preset = try XCTUnwrap(pickVideo.parameters.first { $0.name == "preset" })
        XCTAssertEqual(Set(preset.options ?? []),
                       Set(WebVideoTranscodeOptions.Preset.allCases.map(\.rawValue)),
                       "pickVideo.preset options must match the framework contract")
        XCTAssertEqual(preset.defaultValue, "p1080")
        // Every interface has a button. The eight that used to be explained
        // away (server endpoints, host protocols, the multi-step preview flow)
        // now run from the lab: the server ones with the device's own push
        // key, the host ones through drel://app, the preview through the
        // host panel.
        let withoutButton = interfaces.filter { $0.demo == nil }
        XCTAssertEqual(withoutButton.map(\.id), [], "every interface must have a demo button")
        let demos = Set(interfaces.compactMap(\.demo))
        XCTAssertEqual(demos, ["startGyro", "startAudio", "bluetoothState", "vibrate", "haptic", "capture",
                               "pickImage", "pickVideo", "getLocation", "share", "fullscreen", "clipboard",
                               "addToHomeScreen", "runtime", "getCapabilities",
                               "push", "barkPush", "approvalStatus", "approvalResponse",
                               "route", "appLink", "offline", "openPreview"])
        // A new entry must say how its device card looks; `interface(_:)`
        // falls back to `.action`, so pin the table to the catalogue.
        XCTAssertEqual(Set(SDKLabPresentation.byInterface.keys), Set(interfaces.map(\.id)),
                       "every interface has a presentation, and the table names no entry that is gone")
        for interface in interfaces {
            XCTAssertEqual(interface.presentation, SDKLabPresentation.byInterface[interface.id], interface.id)
            XCTAssertGreaterThan(interface.presentation.pageHeight, 0, interface.id)
            XCTAssertFalse(interface.presentation.cardTitle.isEmpty, interface.id)
        }
        // The shapes that draw their own controls keep the page's web view
        // tall enough to show something; a plain call stays a single button.
        XCTAssertGreaterThan(SDKLabPresentation.video.pageHeight, SDKLabPresentation.action.pageHeight)
        XCTAssertFalse(SDKLabPresentation.video.showsParameterForm)
        XCTAssertTrue(SDKLabPresentation.action.showsParameterForm)
    }

    /// Every catalogue entry and every category carries an icon, and every
    /// icon id resolves to a real Lucide asset in the framework's icon
    /// catalog. The catalog only ships the icons the framework tracks
    /// (73 of them, not the 1703 of the Lucide set), so a plausible-looking
    /// id such as "map-pin" or "hand" is nil at runtime and the row would
    /// render blank — the test fails instead.
    func testEveryEntryAndCategoryHasARealIcon() {
        for interface in SDKLabCatalog.interfaces() {
            XCTAssertFalse(interface.icon.isEmpty, "\(interface.id) has no icon")
            XCTAssertNotNil(UIImage(lucideId: interface.icon),
                            "\(interface.id) names the Lucide icon \"\(interface.icon)\", which is not in the framework's icon catalog")
        }
        for category in SDKLabCategory.allCases {
            XCTAssertNotNil(UIImage(lucideId: category.icon),
                            "category \(category.rawValue) names the Lucide icon \"\(category.icon)\", which is not in the framework's icon catalog")
        }
        // The table names no entry that is not in the catalogue: a renamed or
        // removed entry would otherwise keep a dead row here unnoticed.
        let catalogueIDs = Set(SDKLabCatalog.interfaces().map(\.id))
        XCTAssertEqual(Set(SDKLabCatalog.icons.keys), catalogueIDs)
    }

    func testEveryInterfaceContractIncludesInputOutputAndError() throws {
        for interface in SDKLabCatalog.interfaces() {
            let text = SDKLabSchema.text(for: interface)
            let object = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
            let schema = try XCTUnwrap(object, interface.id)
            let definitions = try XCTUnwrap(schema["$defs"] as? [String: Any], interface.id)
            XCTAssertNotNil(definitions["Input"], interface.id)
            XCTAssertNotNil(definitions["Output"], interface.id)
            XCTAssertNotNil(definitions["Error"], interface.id)
        }
    }

    func testSampleParametersKeepTheirSchemaTypes() throws {
        // A call made with the form's initial values must already satisfy the
        // handler's validation: booleans as booleans, numbers as numbers.
        for interface in SDKLabCatalog.interfaces() {
            let data = try XCTUnwrap(interface.sampleParametersJSON.data(using: .utf8), interface.id)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any], interface.id)
            for parameter in interface.parameters where object[parameter.name] != nil {
                let value = object[parameter.name]!
                switch parameter.type {
                case "boolean":
                    XCTAssertTrue(value is Bool, "\(interface.id).\(parameter.name) must be a boolean, got \(type(of: value))")
                case "integer":
                    XCTAssertTrue(value is Int, "\(interface.id).\(parameter.name) must be an integer, got \(type(of: value))")
                case "number":
                    // JSON does not distinguish 1 from 1.0; what matters to a
                    // handler is that the value is numeric, not a bool/string.
                    XCTAssertTrue((value as? NSNumber) != nil && CFGetTypeID(value as CFTypeRef) != CFBooleanGetTypeID(),
                                  "\(interface.id).\(parameter.name) must be a number, got \(type(of: value))")
                default: break
                }
            }
        }
    }

    func testSchemaTextMatchesTheParameterTable() throws {
        let gyro = try XCTUnwrap(SDKLabCatalog.interfaces().first { $0.id == "sensors" })
        let text = SDKLabSchema.text(for: gyro)
        let object = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        let schema = try XCTUnwrap(object)
        XCTAssertEqual(schema["additionalProperties"] as? Bool, false)
        XCTAssertEqual((schema["required"] as? [String])?.sorted(), ["error", "event", "input", "output"])
        let properties = try XCTUnwrap(schema["properties"] as? [String: Any])
        let definitions = try XCTUnwrap(schema["$defs"] as? [String: Any])
        let input = try XCTUnwrap(definitions["Input"] as? [String: Any])
        XCTAssertEqual(input["additionalProperties"] as? Bool, false)
        XCTAssertEqual((input["required"] as? [String])?.sorted(), ["action", "interval"])
        let inputProperties = try XCTUnwrap(input["properties"] as? [String: Any])
        let action = try XCTUnwrap(inputProperties["action"] as? [String: Any])
        XCTAssertEqual((action["enum"] as? [String])?.count, 4)
        let output = try XCTUnwrap(definitions["Output"] as? [String: Any])
        XCTAssertEqual((output["required"] as? [String])?.sorted(), ["interval", "status"])
        let event = try XCTUnwrap(definitions["Event"] as? [String: Any])
        XCTAssertEqual((event["required"] as? [String])?.count, 4)
    }

    func testExampleAppsLinkBackToTheirInterfaces() {
        for app in SDKLabExampleApps.all {
            XCTAssertFalse(app.interfaces.isEmpty, app.id)
            for interfaceID in app.interfaces {
                XCTAssertFalse(SDKLabExampleApps.apps(for: interfaceID).map(\.id).contains(app.id) == false)
            }
        }
        XCTAssertEqual(SDKLabExampleApps.apps(for: "sensors").count, 2)
        XCTAssertEqual(SDKLabExampleApps.apps(for: "clipboard").map(\.id), ["clipboard-relay"])
    }

    func testExampleAppsLiveOnTheWebsiteUnderTheLab() {
        for app in SDKLabExampleApps.all {
            XCTAssertTrue(SDKLabBridgeHost.LabSite.isExampleURL(app.url), app.id)
            XCTAssertEqual(app.url.host, "drel.app", app.id)
            XCTAssertTrue(app.url.path.hasPrefix("/lab/examples/"), app.id)
        }
    }
}

@MainActor
final class SDKLabFeedbackRequestTests: XCTestCase {
    private let deviceKey = "paired-device-key-0123456789"

    private func makeReport(entries: Int, payloadBytes: Int) -> [String: Any] {
        var list: [[String: Any]] = []
        for index in 0..<entries {
            list.append([
                "action": "getCapabilities",
                "direction": "in",
                "status": "ok",
                "payload": String(repeating: "p", count: payloadBytes) + "\(index)"
            ])
        }
        return ["appVersion": "1.5.8", "build": "172", "sdkVersion": "1.0.0", "entries": list]
    }

    /// The Worker reads the key from `Authorization: Bearer` only. A key in
    /// the JSON body is ignored and the report is rejected with 401.
    func testRequestCarriesBearerHeaderAndBodyHasNoDeviceKey() throws {
        let body = try XCTUnwrap(SDKLabViewModel.feedbackBody(
            report: makeReport(entries: 2, payloadBytes: 10),
            os: "iOS 18.3",
            deviceModel: "iPhone",
            limitBytes: 4096
        ))
        let request = SDKLabViewModel.feedbackRequest(body: body, deviceKey: deviceKey)

        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url, SDKLabVersion.feedbackURL)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(deviceKey)")

        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertNil(json["device_key"])
        XCTAssertEqual(json["os"] as? String, "iOS 18.3")
        XCTAssertEqual((json["entries"] as? [[String: Any]])?.count, 2)
        XCTAssertFalse(try XCTUnwrap(String(bytes: body, encoding: .utf8)).contains(deviceKey))
    }

    func testBodyDropsOldestEntriesUntilItFits() throws {
        let body = try XCTUnwrap(SDKLabViewModel.feedbackBody(
            report: makeReport(entries: 8, payloadBytes: 512),
            os: "iOS 18.3",
            deviceModel: "iPhone",
            limitBytes: 2048
        ))
        XCTAssertLessThanOrEqual(body.count, 2048)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let entries = try XCTUnwrap(json["entries"] as? [[String: Any]])
        XCTAssertLessThan(entries.count, 8)
        let newest = try XCTUnwrap(entries.last?["payload"] as? String)
        XCTAssertTrue(newest.hasSuffix("7"), "the newest entry survives")
    }

    func testBodyNeedsAnEntriesArray() {
        let broken: [String: Any] = ["appVersion": "1.5.8"]
        XCTAssertNil(SDKLabViewModel.feedbackBody(report: broken, os: "iOS", deviceModel: "iPhone", limitBytes: 1024))
    }

    /// 401 / 413 / 429 all come back as `{ "error": "..." }`; the user reads
    /// that text, and a rate limit also says when to try again.
    func testFailureCopyShowsTheWorkerErrorAndRetryAfter() {
        XCTAssertEqual(
            SDKLabViewModel.feedbackFailure(status: 401, transportError: nil, serverError: "Missing device key", retryAfter: nil),
            "反馈失败（401）：Missing device key"
        )
        XCTAssertEqual(
            SDKLabViewModel.feedbackFailure(status: 413, transportError: nil, serverError: "feedback exceeds 64 KB", retryAfter: "0"),
            "反馈失败（413）：feedback exceeds 64 KB"
        )
        let limited = SDKLabViewModel.feedbackFailure(
            status: 429,
            transportError: nil,
            serverError: "Rate limit exceeded: 5 feedback reports per device per hour",
            retryAfter: "3600"
        )
        XCTAssertTrue(limited.contains("（429）"), limited)
        XCTAssertTrue(limited.contains("60 分钟"), limited)
        XCTAssertEqual(
            SDKLabViewModel.feedbackFailure(status: 0, transportError: "offline", serverError: nil, retryAfter: nil),
            "反馈失败：offline"
        )
    }
}

final class SDKLabSiteTests: XCTestCase {
    private func url(_ string: String) -> URL? { URL(string: string) }

    func testLabURLAcceptsThePageDirectoryWithAndWithoutTrailingSlash() {
        // `URL.path` drops the trailing slash; the page is requested as
        // "/lab/v1/" and the website may also answer "/lab/v1/index.html".
        XCTAssertTrue(SDKLabBridgeHost.LabSite.isLabURL(url("https://drel.app/lab/v1/")))
        XCTAssertTrue(SDKLabBridgeHost.LabSite.isLabURL(url("https://drel.app/lab/v1")))
        XCTAssertTrue(SDKLabBridgeHost.LabSite.isLabURL(url("https://drel.app/lab/v1/index.html")))
    }

    func testLabURLAcceptsExamplePagesUnderTheLabOnly() {
        XCTAssertTrue(SDKLabBridgeHost.LabSite.isLabURL(url("https://drel.app/lab/examples/gyro-charge/v1/")))
        XCTAssertTrue(SDKLabBridgeHost.LabSite.isLabURL(url("https://drel.app/lab/examples/motion-compass/v1/index.html")))
        XCTAssertTrue(SDKLabBridgeHost.LabSite.isExampleURL(url("https://drel.app/lab/examples/gyro-charge/v1/")!))
        XCTAssertFalse(SDKLabBridgeHost.LabSite.isExampleURL(url("https://drel.app/lab/v1/")!))
    }

    func testLabURLRejectsEverythingElse() {
        for candidate in [
            "http://drel.app/lab/v1/",
            "https://drel.app.evil.example/lab/v1/",
            "https://evil.example/lab/v1/",
            "https://user@drel.app/lab/v1/",
            "https://drel.app:8443/lab/v1/",
            "https://drel.app/lab/v2/",
            "https://drel.app/lab/v10/",
            "https://drel.app/other/lab/v1/",
            "https://drel.app/lab/../secret",
            "https://drel.app/skills",
        ] {
            XCTAssertFalse(SDKLabBridgeHost.LabSite.isLabURL(url(candidate)), candidate)
        }
        XCTAssertFalse(SDKLabBridgeHost.LabSite.isLabURL(nil))
    }
}
