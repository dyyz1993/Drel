import XCTest
import CryptoKit
import WebKit
import WebBridgeKit
import ZIPFoundation
@testable import Drel

/// Stored push content (ADR-0008) on the phone: the reference of a
/// notification reaches the stored message, the envelope the gateway sealed
/// opens with this phone's key and is checked against the reference, a
/// package is unpacked under the rules a published offline app follows, and
/// the loader talks to the gateway and keeps what it fetched.
final class DrelStoredContentTests: XCTestCase {

    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults.standard
        SelfHostedPushConfiguration.remove()
    }

    override func tearDown() {
        SelfHostedPushConfiguration.remove()
        super.tearDown()
    }

    // MARK: - Helpers

    /// The sender's side of the contract, written from
    /// docs/api/drel-selfhosted-push.md — X25519, HKDF-SHA256 with an empty
    /// salt, AES-256-GCM, `nonce|ciphertext|tag`.
    private func seal(_ plain: Data, to publicKey: Data, messageID: String, lifetime: TimeInterval) throws -> String {
        let recipient = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: publicKey)
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let createdAt = Int(Date().timeIntervalSince1970) - 1
        let expiresAt = createdAt + Int(lifetime)
        let secret = try ephemeral.sharedSecretFromKeyAgreement(with: recipient)
        let key = secret.hkdfDerivedSymmetricKey(
            using: SHA256.self, salt: Data(),
            sharedInfo: Data(("drel.push-envelope.v1|\(messageID)|\(createdAt)|\(expiresAt)").utf8),
            outputByteCount: 32)
        let sealed = try AES.GCM.seal(plain, using: key)
        let json: [String: Any] = [
            "schema": "drel.push-envelope.v1", "messageID": messageID, "createdAt": createdAt, "expiresAt": expiresAt,
            "ephemeralPublicKey": base64url(ephemeral.publicKey.rawRepresentation),
            "ciphertext": base64url(sealed.combined!)
        ]
        return base64url(try JSONSerialization.data(withJSONObject: json))
    }

    private func base64url(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private func base64urlDecoded(_ value: String) -> Data {
        var base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        return Data(base64Encoded: base64)!
    }

    private struct Sealed {
        let privateKey: Data
        let publicKey: Data
        let plain: Data
        let reference: DrelStoredContent.Reference
        let envelope: String
    }

    private func sealedMarkdown(_ text: String, id: String = "abcdefghijklmnopqrstuv") throws -> Sealed {
        let key = Curve25519.KeyAgreement.PrivateKey()
        let json: [String: Any] = ["schema": "drel.content.v1", "kind": "markdown", "markdown": text, "messageId": id]
        let plain = try JSONSerialization.data(withJSONObject: json)
        let digest = SHA256.hash(data: plain).map { String(format: "%02x", $0) }.joined()
        let reference = DrelStoredContent.Reference(id: id, kind: .markdown, bytes: plain.count, sha256: digest)
        return Sealed(
            privateKey: key.rawRepresentation, publicKey: key.publicKey.rawRepresentation, plain: plain,
            reference: reference, envelope: try seal(plain, to: key.publicKey.rawRepresentation, messageID: id, lifetime: 30 * 86400))
    }

    private func zip(_ entries: [(path: String, type: Entry.EntryType, data: Data)]) throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("drel-test-\(UUID().uuidString).zip")
        let archive = try Archive(url: url, accessMode: .create)
        for entry in entries {
            let data = entry.data
            try archive.addEntry(with: entry.path, type: entry.type, uncompressedSize: Int64(data.count)) { position, size in
                let start = Int(position)
                return data.subdata(in: start..<(start + Int(size)))
            }
        }
        return base64url(try Data(contentsOf: url))
    }

    private func fixture() throws -> (privateKey: Data, plain: Data, reference: DrelStoredContent.Reference, envelope: String) {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "stored-content-vector", withExtension: "json"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let reference = try XCTUnwrap(json["reference"] as? [String: Any])
        return (
            privateKey: base64urlDecoded(try XCTUnwrap(json["privateKey"] as? String)),
            plain: Data(try XCTUnwrap(json["plain"] as? String).utf8),
            reference: DrelStoredContent.Reference(
                id: try XCTUnwrap(reference["id"] as? String), kind: .markdown,
                bytes: try XCTUnwrap((reference["bytes"] as? NSNumber)?.intValue),
                sha256: try XCTUnwrap(reference["sha256"] as? String)),
            envelope: try XCTUnwrap(json["envelope"] as? String)
        )
    }

    // MARK: - Reference

    func testReferenceTravelsThroughThePayloadMapper() throws {
        let reference: [String: Any] = ["id": "abcdefghijklmnopqrstuv", "kind": "package", "bytes": 120, "sha256": "AB" + String(repeating: "0", count: 62)]
        let userInfo: [AnyHashable: Any] = [
            "title": "小工具", "body": "打开", "messageId": "m1", "contentRef": reference
        ]
        XCTAssertEqual(
            DrelStoredContent.reference(userInfo: userInfo),
            DrelStoredContent.Reference(id: "abcdefghijklmnopqrstuv", kind: .package, bytes: 120, sha256: "ab" + String(repeating: "0", count: 62)))

        let flat = DrelStoredContent.flattening(userInfo)
        XCTAssertNil(flat["contentRef"], "the object is replaced, not kept beside")
        let payload = NotificationPayloadMapper.makePayload(identifier: "m1", userInfo: flat)
        XCTAssertEqual(payload.title, "小工具")
        XCTAssertEqual(DrelStoredContent.reference(in: payload)?.kind, .package)
        XCTAssertEqual(DrelStoredContent.reference(in: payload)?.fetchPath, "/api/v1/content/abcdefghijklmnopqrstuv")
    }

    func testMalformedReferenceIsIgnoredAndLeavesThePayloadAlone() {
        let good = ["id": "abcdefghijklmnopqrstuv", "kind": "markdown", "bytes": 1, "sha256": String(repeating: "a", count: 64)] as [String: Any]
        for broken in [
            good.merging(["id": "../escape"]) { $1 },
            good.merging(["id": "short"]) { $1 },
            good.merging(["kind": "pdf"]) { $1 },
            good.merging(["sha256": "zz"]) { $1 },
            good.merging(["bytes": "many"]) { $1 },
            ["kind": "markdown", "bytes": 1, "sha256": String(repeating: "a", count: 64)] as [String: Any]
        ] {
            let userInfo: [AnyHashable: Any] = ["title": "t", "body": "b", "contentRef": broken]
            XCTAssertNil(DrelStoredContent.reference(userInfo: userInfo), "\(broken)")
            XCTAssertTrue((DrelStoredContent.flattening(userInfo)["contentRef"] as? [String: Any]) != nil, "nothing to flatten, nothing changed")
        }
        let payload = NotificationPayloadMapper.makePayload(
            identifier: "m", userInfo: ["title": "t", "body": "b"])
        XCTAssertNil(DrelStoredContent.reference(in: payload))
    }

    // MARK: - Opening

    func testOpensTheEnvelopeTheCloudflareGatewaySealed() throws {
        let vector = try fixture()
        let plain = try DrelStoredContent.open(envelope: vector.envelope, privateKey: vector.privateKey)
        XCTAssertEqual(plain, vector.plain)
        let document = try DrelStoredContent.document(plain: plain, for: vector.reference)
        XCTAssertEqual(document.kind, "markdown")
        XCTAssertTrue(document.markdown?.contains("envelope.js") == true)
    }

    func testOpeningChecksTheReferenceAndTheKey() throws {
        let sealed = try sealedMarkdown("# 周报\n\n正文")
        let plain = try DrelStoredContent.open(envelope: sealed.envelope, privateKey: sealed.privateKey)
        XCTAssertEqual(plain, sealed.plain)
        XCTAssertNoThrow(try DrelStoredContent.document(plain: plain, for: sealed.reference))

        // Another key does not open it.
        let stranger = Curve25519.KeyAgreement.PrivateKey()
        XCTAssertThrowsError(try DrelStoredContent.open(envelope: sealed.envelope, privateKey: stranger.rawRepresentation)) { error in
            XCTAssertEqual(error as? DrelStoredContent.OpenError, .decryptionFailed)
        }
        // What the reference announces must be what was opened.
        XCTAssertThrowsError(try DrelStoredContent.document(plain: plain, for: DrelStoredContent.Reference(
            id: sealed.reference.id, kind: .markdown, bytes: sealed.plain.count + 1, sha256: sealed.reference.sha256))) { error in
            XCTAssertEqual(error as? DrelStoredContent.OpenError, .mismatch)
        }
        XCTAssertThrowsError(try DrelStoredContent.document(plain: plain, for: DrelStoredContent.Reference(
            id: sealed.reference.id, kind: .html, bytes: sealed.plain.count, sha256: sealed.reference.sha256))) { error in
            XCTAssertEqual(error as? DrelStoredContent.OpenError, .mismatch)
        }
        XCTAssertThrowsError(try DrelStoredContent.document(plain: plain, for: DrelStoredContent.Reference(
            id: "zyxwvutsrqponmlkjihgfe", kind: .markdown,
            bytes: sealed.plain.count, sha256: sealed.reference.sha256))) { error in
            XCTAssertEqual(error as? DrelStoredContent.OpenError, .mismatch)
        }
        // Other text of the same length, sealed again to the same key and id:
        // it still opens and still decodes, so only the digest can tell.
        let other = Data(try XCTUnwrap(String(data: sealed.plain, encoding: .utf8))
            .replacingOccurrences(of: "正文", with: "内文").utf8)
        XCTAssertEqual(other.count, sealed.plain.count)
        let otherPlain = try DrelStoredContent.open(
            envelope: try seal(other, to: sealed.publicKey, messageID: sealed.reference.id, lifetime: 3600),
            privateKey: sealed.privateKey)
        XCTAssertEqual(otherPlain, other)
        XCTAssertNoThrow(try JSONSerialization.jsonObject(with: otherPlain))
        XCTAssertThrowsError(try DrelStoredContent.document(plain: otherPlain, for: sealed.reference)) { error in
            XCTAssertEqual(error as? DrelStoredContent.OpenError, .mismatch)
        }
        // Expired on the gateway's clock is expired here.
        let expired = try seal(sealed.plain, to: sealed.publicKey, messageID: sealed.reference.id, lifetime: -10)
        XCTAssertThrowsError(try DrelStoredContent.open(envelope: expired, privateKey: sealed.privateKey)) { error in
            XCTAssertEqual(error as? DrelStoredContent.OpenError, .expired)
        }
        XCTAssertThrowsError(try DrelStoredContent.open(envelope: "not-an-envelope", privateKey: sealed.privateKey)) { error in
            XCTAssertEqual(error as? DrelStoredContent.OpenError, .invalidEnvelope)
        }
    }

    // MARK: - Store

    func testStoreKeepsTextAndReopenIt() throws {
        let sealed = try sealedMarkdown("# 缓存\n\n第二次打开不再联网")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("store-\(UUID().uuidString)")
        let store = DrelStoredContent.Store(directory: root)
        XCTAssertNil(store.cached(sealed.reference))
        let saved = try store.save(plain: sealed.plain, document: try DrelStoredContent.document(plain: sealed.plain, for: sealed.reference), for: sealed.reference)
        XCTAssertEqual(saved, .markdown("# 缓存\n\n第二次打开不再联网"))
        XCTAssertEqual(DrelStoredContent.Store(directory: root).cached(sealed.reference), saved, "a new store over the same directory finds it")
        // A record that no longer matches the reference is not served.
        let url = root.appendingPathComponent(sealed.reference.id + ".json")
        try sealed.plain.dropLast(2).write(to: url)
        XCTAssertNil(DrelStoredContent.Store(directory: root).cached(sealed.reference))
        store.remove(sealed.reference)
        XCTAssertNil(store.cached(sealed.reference))
    }

    func testStoreUnpacksAPackageAndServesItOffline() throws {
        let id = "qrstuvabcdefghijklmnop"
        let zip = try zip([
            ("index.html", .file, Data("<!doctype html><title>工具</title><p>你好</p>".utf8)),
            ("assets/app.js", .file, Data("console.log('hi')".utf8)),
            ("assets", .directory, Data()),
            ("style.css", .file, Data("p{color:red}".utf8))
        ])
        let plain = try JSONSerialization.data(withJSONObject: [
            "schema": "drel.content.v1", "kind": "package", "package": zip, "entry": "index.html", "messageId": id
        ])
        let reference = DrelStoredContent.Reference(
            id: id, kind: .package, bytes: plain.count,
            sha256: SHA256.hash(data: plain).map { String(format: "%02x", $0) }.joined())
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("package-\(UUID().uuidString)")
        let store = DrelStoredContent.Store(directory: root)
        let saved = try store.save(plain: plain, document: try DrelStoredContent.document(plain: plain, for: reference), for: reference)
        guard case .package(let directory, let entry) = saved else { return XCTFail("expected a package, got \(saved)") }
        XCTAssertEqual(entry, "index.html")
        XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent("assets/app.js"), encoding: .utf8), "console.log('hi')")
        XCTAssertEqual(DrelStoredContent.Store(directory: root).cached(reference), saved)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).count, 2, "the record and the directory; no zip kept")
    }

    func testStoreDropsWhatNoMessageReferencesAndKeepsATotal() throws {
        let a = try sealedMarkdown("# a", id: "aaaaaaaaaaaaaaaaaaaaaa")
        let b = try sealedMarkdown("# b", id: "bbbbbbbbbbbbbbbbbbbbbb")
        let document = { (sealed: Sealed) in try DrelStoredContent.document(plain: sealed.plain, for: sealed.reference) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("prune-\(UUID().uuidString)")
        let store = DrelStoredContent.Store(directory: root)
        _ = try store.save(plain: a.plain, document: document(a), for: a.reference)
        _ = try store.save(plain: b.plain, document: document(b), for: b.reference)
        let zip = try zip([("index.html", .file, Data("<p>x</p>".utf8))])
        let packageId = "cccccccccccccccccccccc"
        let package = try JSONSerialization.data(withJSONObject: [
            "schema": "drel.content.v1", "kind": "package", "package": zip, "messageId": packageId
        ])
        let packageReference = DrelStoredContent.Reference(
            id: packageId, kind: .package, bytes: package.count,
            sha256: SHA256.hash(data: package).map { String(format: "%02x", $0) }.joined())
        _ = try store.save(plain: package, document: try DrelStoredContent.document(plain: package, for: packageReference), for: packageReference)

        // A deleted message takes its content with it — a package's files too.
        store.prune(keeping: [a.reference.id])
        XCTAssertNotNil(store.cached(a.reference))
        XCTAssertNil(store.cached(b.reference))
        XCTAssertNil(store.cached(packageReference))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [a.reference.id + ".json"])

        // Past the total, the oldest content goes first.
        let record = root.appendingPathComponent(a.reference.id + ".json").path
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: record)
        let roomForBoth = DrelStoredContent.Store(directory: root, maxTotalBytes: a.plain.count + b.plain.count + 1)
        _ = try roomForBoth.save(plain: b.plain, document: document(b), for: b.reference)
        XCTAssertNotNil(roomForBoth.cached(a.reference))
        XCTAssertNotNil(roomForBoth.cached(b.reference))
        let oneTooMany = DrelStoredContent.Store(directory: root, maxTotalBytes: a.plain.count + b.plain.count - 1)
        _ = try oneTooMany.save(plain: b.plain, document: document(b), for: b.reference)
        XCTAssertNil(oneTooMany.cached(a.reference), "the oldest content goes first")
        XCTAssertNotNil(oneTooMany.cached(b.reference))
    }

    /// The page of a package is a file page: its own `assets/` must reach it,
    /// which the stylesheet painting the body shows.
    @MainActor
    func testPackagePageLoadsThePackagesOwnStylesheet() async throws {
        let id = "lmnopqrstabcdefghij"
        let zip = try zip([
            ("index.html", .file, Data(
                "<!doctype html><html><head><link rel='stylesheet' href='assets/style.css'></head><body><h1>Styled</h1></body></html>".utf8)),
            ("assets/style.css", .file, Data("body{background-color:rgb(18,52,86);margin:40px}".utf8)),
        ])
        let plain = try JSONSerialization.data(withJSONObject: [
            "schema": "drel.content.v1", "kind": "package", "package": zip, "entry": "index.html", "messageId": id
        ])
        let reference = DrelStoredContent.Reference(
            id: id, kind: .package, bytes: plain.count,
            sha256: SHA256.hash(data: plain).map { String(format: "%02x", $0) }.joined())
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("page-\(UUID().uuidString)")
        let saved = try DrelStoredContent.Store(directory: root).save(
            plain: plain, document: try DrelStoredContent.document(plain: plain, for: reference), for: reference)
        guard case .package(let directory, let entry) = saved else { return XCTFail("expected a package, got \(saved)") }
        let controller = StoredContentPageViewController(title: "Styled", directory: directory, entry: entry)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.loadViewIfNeeded()
        let web = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? WKWebView }.first)
        // The stylesheet blocks painting, not parsing: `document.body` is
        // there before `assets/style.css` has arrived, so wait for the value.
        let wanted = "rgb(18, 52, 86)|40px"
        var style = ""
        for _ in 0..<60 {
            style = (try? await web.evaluateJavaScript(
                "document.body ? getComputedStyle(document.body).backgroundColor + '|' + getComputedStyle(document.body).marginTop : ''"
            )) as? String ?? ""
            if style == wanted { break }
            try await Task.sleep(nanoseconds: 500_000_000)
        }
        let facts = (try? await web.evaluateJavaScript(
            "document.styleSheets.length + '|' + performance.getEntriesByType('resource').length + '|' + location.href"
        )) as? String ?? ""
        XCTAssertEqual(style, wanted, "the package's own stylesheet must reach the page (directory hasDirectoryPath: \(directory.hasDirectoryPath); styleSheets|resources|url: \(facts))")
    }

    // MARK: - Package rules

    func testPackageRefusesWhatAPublishedAppMayNotContain() throws {
        // Returns what `unpack` threw, nil when it wrote the package. A path
        // the zip writer itself refuses counts as `unsafePath(refusing)`: the
        // entry never reaches the phone either way.
        func unpack(_ entries: [(path: String, type: Entry.EntryType, data: Data)], refusing: String) -> DrelStoredContent.PackageError? {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("unpack-\(UUID().uuidString)")
            let package: String
            do { package = try zip(entries) } catch { return .unsafePath(refusing) }
            do {
                try DrelStoredContent.unpack(package: package, into: directory)
                return nil
            } catch { return (error as? DrelStoredContent.PackageError).map { $0 } ?? .unsafePath(refusing) }
        }
        let html = Data("<p>x</p>".utf8)
        XCTAssertEqual(unpack([("index.html", .file, html)], refusing: "index.html"), nil)
        XCTAssertEqual(unpack([("index.html", .file, html), ("run.exe", .file, html)], refusing: "run.exe"), .disallowedEntry("run.exe"))
        XCTAssertEqual(unpack([("index.html", .file, html), ("noextension", .file, html)], refusing: "noextension"), .disallowedEntry("noextension"))
        XCTAssertEqual(unpack([("index.html", .file, html), ("link.html", .symlink, Data("/etc/passwd".utf8))], refusing: "link.html"), .unsafePath("link.html"))
        for path in ["../../escape.html", "/absolute.html", "a//b.html", "a\\b.html", "a/../b.html"] {
            XCTAssertEqual(unpack([("index.html", .file, html), (path, .file, html)], refusing: path), .unsafePath(path), path)
        }
        let many = (0..<257).map { ("f\($0).html", Entry.EntryType.file, html) }
        XCTAssertEqual(unpack(many, refusing: "f256.html"), .tooManyEntries)
        XCTAssertEqual(unpack([], refusing: ""), .notZip)
        XCTAssertThrowsError(try DrelStoredContent.unpack(package: base64url(Data("not a zip".utf8)), into: FileManager.default.temporaryDirectory)) { error in
            XCTAssertEqual(error as? DrelStoredContent.PackageError, .notZip)
        }
        // More than the limit unpacked is refused before a byte is written.
        let big = Data(repeating: 0x41, count: 256 * 1024)
        let oversized = try zip([("index.html", .file, big)])
        XCTAssertThrowsError(try DrelStoredContent.unpack(
            package: oversized, into: FileManager.default.temporaryDirectory.appendingPathComponent("oversized-\(UUID().uuidString)"),
            maxBytes: 64 * 1024)) { error in
            XCTAssertEqual(error as? DrelStoredContent.PackageError, .tooLarge)
        }
    }

    func testEntryPathRules() {
        XCTAssertTrue(DrelStoredContent.isSafeEntryPath("index.html"))
        XCTAssertTrue(DrelStoredContent.isSafeEntryPath("assets/app.js"))
        XCTAssertTrue(DrelStoredContent.isSafeEntryPath("assets/"))
        XCTAssertTrue(DrelStoredContent.isSafeEntryPath("中文/页面.html"))
        for bad in ["", "/abs", "../x", "a/../b", "a/./b", "a//b", "a\\b", "a\0b", "a/\n"] {
            XCTAssertFalse(DrelStoredContent.isSafeEntryPath(bad), "\"\(bad)\"")
        }
        XCTAssertTrue(DrelStoredContent.isValidEntry("index.html"))
        XCTAssertTrue(DrelStoredContent.isValidEntry("pages/report.html"))
        XCTAssertFalse(DrelStoredContent.isValidEntry("../index.html"))
        XCTAssertFalse(DrelStoredContent.isValidEntry("/index.html"))
        XCTAssertFalse(DrelStoredContent.isValidEntry("index.htm"))
        XCTAssertFalse(DrelStoredContent.isValidEntry("pages//index.html"))
    }

    // MARK: - Loader

    private final class StubProtocol: URLProtocol {
        nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            guard let handler = Self.handler else { return }
            do {
                let (response, data) = try handler(request)
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }
        override func stopLoading() {}
    }

    private func stubSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: configuration)
    }

    private func answer(_ sealed: Sealed, id: String? = nil) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["schema": "drel.content.v1", "id": id ?? sealed.reference.id, "envelope": sealed.envelope])
    }

    private func store() -> DrelStoredContent.Store {
        DrelStoredContent.Store(directory: FileManager.default.temporaryDirectory.appendingPathComponent("loader-\(UUID().uuidString)"))
    }

    func testLoaderFetchesOpensAndKeeps() async throws {
        let sealed = try sealedMarkdown("# 周报\n\n从网关取回")
        let reader = String(repeating: "r", count: 43)
        let gateway = DrelStoredContentLoader.Gateway(baseURL: try XCTUnwrap(URL(string: "https://push.example.test")), readerToken: reader)
        let seen = RequestBox()
        StubProtocol.handler = { request in
            seen.url = request.url
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, try self.answer(sealed))
        }
        let store = store()
        let result = await DrelStoredContentLoader.load(
            sealed.reference, store: store, session: stubSession(), gateway: gateway, privateKey: sealed.privateKey)
        XCTAssertEqual(try result.get(), .markdown("# 周报\n\n从网关取回"))
        XCTAssertEqual(seen.url?.absoluteString, "https://push.example.test/api/v1/content/abcdefghijklmnopqrstuv?reader=\(reader)")
        // Again: from the cache, without the network.
        StubProtocol.handler = { _ in throw URLError(.notConnectedToInternet) }
        let again = await DrelStoredContentLoader.load(
            sealed.reference, store: store, session: stubSession(), gateway: gateway, privateKey: sealed.privateKey)
        XCTAssertEqual(try again.get(), .markdown("# 周报\n\n从网关取回"))
    }

    func testLoaderReportsWhatTheGatewayAnswers() async throws {
        let sealed = try sealedMarkdown("# x")
        let gateway = DrelStoredContentLoader.Gateway(baseURL: try XCTUnwrap(URL(string: "https://push.example.test")), readerToken: String(repeating: "r", count: 43))
        func load(status: Int?, body: Data? = nil, key: Data? = sealed.privateKey) async -> DrelStoredContentLoader.Failure? {
            StubProtocol.handler = { request in
                if let status {
                    return (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, body ?? Data())
                }
                throw URLError(.notConnectedToInternet)
            }
            let result = await DrelStoredContentLoader.load(
                sealed.reference, store: store(), session: stubSession(), gateway: gateway, privateKey: key)
            if case .failure(let failure) = result { return failure }
            return nil
        }
        let cases: [(Int?, DrelStoredContentLoader.Failure)] = [(401, .unauthorized), (404, .gone), (500, .invalidContent), (nil, .offline)]
        for (status, expected) in cases {
            let failure = await load(status: status)
            XCTAssertEqual(failure, expected)
        }
        var failure = await load(status: 200, body: try answer(sealed, id: "wrong"))
        XCTAssertEqual(failure, .invalidContent)
        failure = await load(status: 200, body: Data("{\"schema\":\"drel.content.v1\"}".utf8))
        XCTAssertEqual(failure, .invalidContent)
        let stranger = Curve25519.KeyAgreement.PrivateKey()
        failure = await load(status: 200, key: stranger.rawRepresentation)
        XCTAssertEqual(failure, .invalidContent)
        // Without a gateway configured, nothing is asked of the network.
        let asked = RequestBox()
        StubProtocol.handler = { request in asked.url = request.url; throw URLError(.badURL) }
        let none = await DrelStoredContentLoader.load(sealed.reference, store: store(), session: stubSession(), privateKey: sealed.privateKey)
        guard case .failure(let noGateway) = none else { return XCTFail("expected noGateway, got \(none)") }
        XCTAssertEqual(noGateway, .noGateway)
        XCTAssertNil(asked.url)
    }

    private final class RequestBox {
        var url: URL?
    }

    func testGatewayComesFromTheConfiguration() throws {
        let reader = String(repeating: "k", count: 43)
        var configuration = SelfHostedPushConfiguration(
            name: "Relay", serverURL: "https://push.example.test", registrationPath: "/self-hosted/register",
            pairingPath: "/self-hosted/pairings", deviceKey: "device-key-for-test", relayKind: .selfHostedDirect,
            unregisterPath: nil, recipientPath: nil, deliveryPath: nil, envelopeSchema: nil, pullPath: nil, waitPath: nil,
            requiresPairingToken: nil, appGatewayID: nil)
        XCTAssertNil(DrelStoredContentLoader.gateway())
        configuration.readerToken = reader
        configuration.save()
        XCTAssertEqual(DrelStoredContentLoader.gateway(), .init(baseURL: try XCTUnwrap(URL(string: "https://push.example.test")), readerToken: reader))
        XCTAssertEqual(SelfHostedPushConfiguration.load()?.readerToken, reader, "the token survives a restart")
        // A token of the wrong shape is not one.
        configuration.readerToken = "short"
        configuration.save()
        XCTAssertNil(DrelStoredContentLoader.gateway())
    }
}
