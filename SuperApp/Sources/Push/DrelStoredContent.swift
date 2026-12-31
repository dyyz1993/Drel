import CryptoKit
import Foundation
import WebBridgeKit
import ZIPFoundation

/// Stored push content (ADR-0008). A notification carries a reference in
/// place of the text; the text itself waits on the self-hosted gateway,
/// sealed to this phone, and is fetched the first time the message is opened
/// and kept afterwards, so it opens offline from then on. The official
/// service does not store content and never sends a reference.
enum DrelStoredContent {

    static let schema = "drel.content.v1"

    enum Kind: String, Codable {
        case markdown, html, package
    }

    /// What the notification carries in place of the text.
    struct Reference: Equatable, Codable {
        let id: String
        let kind: Kind
        let bytes: Int
        let sha256: String

        static let idPattern = "^[A-Za-z0-9_-]{22}$"
        static let pathPrefix = "/api/v1/content/"

        /// Built from the id, never read from the notification, so a
        /// reference cannot point anywhere but this gateway's content.
        var fetchPath: String { Self.pathPrefix + id }
    }

    /// The decrypted document, as the gateway sealed it.
    struct Document: Decodable, Equatable {
        let schema: String
        let kind: String
        let markdown: String?
        let html: String?
        let package: String?
        let entry: String?
        let messageId: String?
    }

    /// What the detail screen renders.
    enum Content: Equatable {
        case markdown(String)
        case html(String)
        case package(directory: URL, entry: String)
    }

    /// The reference rides in `MessagePayload.userInfo`, which keeps strings
    /// only: as the JSON of `Reference`, under this key.
    static let userInfoKey = "drelContentRef"

    // MARK: - Reference

    /// Reads the reference of a decrypted notification: the `contentRef`
    /// object the gateway put in the payload.
    static func reference(userInfo: [AnyHashable: Any]) -> Reference? {
        guard let raw = userInfo["contentRef"] as? [String: Any],
              let id = raw["id"] as? String, id.range(of: Reference.idPattern, options: .regularExpression) != nil,
              let kind = (raw["kind"] as? String).flatMap(Kind.init(rawValue:)),
              let bytes = (raw["bytes"] as? NSNumber)?.intValue, bytes >= 0,
              let sha256 = raw["sha256"] as? String, sha256.range(of: "^[0-9a-fA-F]{64}$", options: .regularExpression) != nil
        else { return nil }
        return Reference(id: id, kind: kind, bytes: bytes, sha256: sha256.lowercased())
    }

    /// Turns the reference into the string the payload mapper keeps. Call it
    /// on the decrypted userInfo before `NotificationPayloadMapper`.
    static func flattening(_ userInfo: [AnyHashable: Any]) -> [AnyHashable: Any] {
        guard let reference = reference(userInfo: userInfo),
              let data = try? JSONEncoder().encode(reference) else { return userInfo }
        var flat = userInfo
        flat.removeValue(forKey: "contentRef")
        flat[userInfoKey] = String(data: data, encoding: .utf8)
        return flat
    }

    /// The reference of a stored message, or nil for a message without one.
    static func reference(in payload: MessagePayload) -> Reference? {
        guard let json = payload.userInfo?[userInfoKey], let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Reference.self, from: data)
    }

    /// A deleted message takes its content with it: whenever the message
    /// store changes, content no message references any more is dropped.
    static func followMessages(center: NotificationCenter = .default) {
        center.addObserver(forName: MessageEngine.storeDidChangeNotification, object: nil, queue: nil) { _ in
            Task { @MainActor in
                let kept = Set(await MessageEngine.shared.getMessages().compactMap { reference(in: $0.payload)?.id })
                Task.detached(priority: .utility) { Store().prune(keeping: kept) }
            }
        }
    }

    // MARK: - Opening

    enum OpenError: Error, Equatable {
        case invalidEnvelope
        case expired
        case decryptionFailed
        /// Not what the reference announced: another id, kind, size or digest.
        case mismatch
    }

    private struct Envelope: Codable {
        let schema: String
        let messageID: String
        let createdAt: Int
        let expiresAt: Int
        let ephemeralPublicKey: String
        let ciphertext: String
    }

    /// This installation's X25519 private key, from the App Group the
    /// framework keeps it in. The key never leaves the phone; the app reads
    /// it where the notification extension does.
    static func privateKeyData() -> Data? {
        let suite = UserDefaults(suiteName: SelfHostedPushCrypto.sharedDefaultsSuite)
        if let data = suite?.data(forKey: WBKPushWireContract.selfHostedPrivateKeyDefaultsKey) { return data }
        #if DEBUG
        // UI tests run unsigned in the simulator, which has no App Group.
        if ProcessInfo.processInfo.arguments.contains(where: { $0 == "--ui-testing" || $0 == "-UITesting" || $0 == "--UITesting" }),
           let data = UserDefaults.standard.data(forKey: "drel.selfhosted-push.x25519-private-key.ui-testing") {
            return data
        }
        #endif
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: SelfHostedPushCrypto.sharedDefaultsSuite) else { return nil }
        return try? Data(contentsOf: container.appendingPathComponent(SelfHostedPushCrypto.privateKeyFileSubpath))
    }

    /// Opens an envelope to its plaintext bytes — the same format and
    /// algorithm that opens notifications (`drel.push-envelope.v1`: X25519,
    /// HKDF-SHA256, AES-256-GCM).
    static func open(envelope: String, privateKey: Data, now: Date = Date()) throws -> Data {
        guard let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: privateKey),
              let data = base64URLDecoded(envelope),
              let sealedEnvelope = try? JSONDecoder().decode(Envelope.self, from: data),
              sealedEnvelope.schema == WBKPushWireContract.selfHostedSchema,
              let ephemeralData = base64URLDecoded(sealedEnvelope.ephemeralPublicKey),
              let ephemeral = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: ephemeralData),
              let combined = base64URLDecoded(sealedEnvelope.ciphertext),
              let sealed = try? AES.GCM.SealedBox(combined: combined) else {
            throw OpenError.invalidEnvelope
        }
        guard sealedEnvelope.expiresAt > Int(now.timeIntervalSince1970) else { throw OpenError.expired }
        do {
            let secret = try key.sharedSecretFromKeyAgreement(with: ephemeral)
            let symmetricKey = secret.hkdfDerivedSymmetricKey(
                using: SHA256.self,
                salt: Data(),
                sharedInfo: WBKPushWireContract.selfHostedAssociatedData(
                    messageID: sealedEnvelope.messageID,
                    createdAt: sealedEnvelope.createdAt,
                    expiresAt: sealedEnvelope.expiresAt
                ),
                outputByteCount: 32
            )
            return try AES.GCM.open(sealed, using: symmetricKey)
        } catch {
            throw OpenError.decryptionFailed
        }
    }

    /// Checks the decrypted bytes against the reference — the id, the kind,
    /// the length and the digest the notification announced — and reads them.
    static func document(plain: Data, for reference: Reference) throws -> Document {
        guard let document = try? JSONDecoder().decode(Document.self, from: plain),
              document.schema == schema, document.messageId == reference.id,
              document.kind == reference.kind.rawValue else { throw OpenError.mismatch }
        switch reference.kind {
        case .markdown:
            guard let text = document.markdown, !text.isEmpty else { throw OpenError.mismatch }
        case .html:
            guard let text = document.html, !text.isEmpty else { throw OpenError.mismatch }
        case .package:
            guard let zip = document.package, !zip.isEmpty else { throw OpenError.mismatch }
        }
        let digest = SHA256.hash(data: plain).map { String(format: "%02x", $0) }.joined()
        guard plain.count == reference.bytes, digest == reference.sha256 else { throw OpenError.mismatch }
        return document
    }

    static func base64URLDecoded(_ value: String) -> Data? {
        var base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        return Data(base64Encoded: base64)
    }

    // MARK: - Package

    /// The limits of a pushed package, the ones a published offline app has.
    enum PackageLimit {
        static let maxEntries = 256
        static let maxBytes = 64 * 1024 * 1024
        static let allowedExtensions: Set<String> = [
            "html", "css", "js", "json", "txt", "svg", "png", "jpg", "jpeg", "webp", "gif", "woff2"
        ]
    }

    enum PackageError: Error, Equatable {
        case notZip
        case tooManyEntries
        case tooLarge
        case unsafePath(String)
        case disallowedEntry(String)
        case missingEntry
    }

    static func isSafeEntryPath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"), !path.contains("\0"),
              path.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return false }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        // A trailing slash marks a directory; an empty component elsewhere
        // (`a//b`) or a dot component is not a path the package may carry.
        for (index, component) in components.enumerated() {
            if component.isEmpty {
                if index != components.count - 1 { return false }
                continue
            }
            if component == "." || component == ".." { return false }
        }
        return true
    }

    static func isAllowedFile(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
        return PackageLimit.allowedExtensions.contains(String(name[name.index(after: dot)...]).lowercased())
    }

    /// The entry point of a package: a relative `.html` path inside it.
    static func isValidEntry(_ entry: String) -> Bool {
        guard entry.range(of: "^[\\w.-]+(?:/[\\w.-]+)*\\.html$", options: .regularExpression) != nil,
              !entry.contains("..") else { return false }
        return true
    }

    /// Unpacks a base64 zip into `directory`, refusing what a published
    /// offline app may not contain either: more than 256 entries, more than
    /// 64 MiB unpacked, absolute paths or `..`, symbolic links, and file
    /// types outside the catalog's list. The bytes that actually come out are
    /// counted too, so a header that understates a file stops it. Returns
    /// the number of files written.
    @discardableResult
    static func unpack(package: String, into directory: URL, maxBytes: Int = PackageLimit.maxBytes) throws -> Int {
        guard let zipData = base64URLDecoded(package), zipData.count >= 4,
              zipData.prefix(2) == Data([0x50, 0x4b]) else { throw PackageError.notZip }
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let zipURL = fileManager.temporaryDirectory.appendingPathComponent("drel-content-\(UUID().uuidString).zip")
        defer { try? fileManager.removeItem(at: zipURL) }
        try zipData.write(to: zipURL, options: [.atomic])

        let archive: Archive
        do { archive = try Archive(url: zipURL, accessMode: .read) } catch { throw PackageError.notZip }

        // Pass one: every entry is judged before a byte is written.
        var files = 0
        var total: UInt64 = 0
        for entry in archive {
            guard isSafeEntryPath(entry.path) else { throw PackageError.unsafePath(entry.path) }
            switch entry.type {
            case .directory:
                continue
            case .symlink:
                throw PackageError.unsafePath(entry.path)
            case .file:
                guard isAllowedFile(entry.path) else { throw PackageError.disallowedEntry(entry.path) }
            @unknown default:
                throw PackageError.disallowedEntry(entry.path)
            }
            files += 1
            guard files <= PackageLimit.maxEntries else { throw PackageError.tooManyEntries }
            total += entry.uncompressedSize
            guard total <= UInt64(maxBytes) else { throw PackageError.tooLarge }
        }
        guard files > 0 else { throw PackageError.notZip }

        // Pass two: one entry at a time, each into a file created here so no
        // existing link is followed.
        var written: UInt64 = 0
        for entry in archive where entry.type == .file {
            let destination = directory.appendingPathComponent(entry.path)
            try fileManager.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard !fileManager.fileExists(atPath: destination.path),
                  fileManager.createFile(atPath: destination.path, contents: nil) else {
                throw PackageError.unsafePath(entry.path)
            }
            let handle = try FileHandle(forWritingTo: destination)
            defer { try? handle.close() }
            _ = try archive.extract(entry) { chunk in
                written += UInt64(chunk.count)
                guard written <= UInt64(maxBytes) else { throw PackageError.tooLarge }
                try handle.write(contentsOf: chunk)
            }
        }
        return files
    }

    // MARK: - Cache

    /// Where opened content is kept: Application Support, which the system
    /// does not reclaim (unlike Caches), so a message stays readable offline.
    /// It is bounded here instead: a deleted message takes its content with
    /// it, and past a total the oldest content goes first.
    struct Store {
        let root: URL
        /// What is kept in all, unpacked packages included.
        let maxTotalBytes: Int

        static let defaultMaxTotalBytes = 256 * 1024 * 1024

        init(directory: URL? = nil, maxTotalBytes: Int = Store.defaultMaxTotalBytes) {
            if let directory {
                root = directory
            } else {
                let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                root = support.appendingPathComponent("DrelStoredContent", isDirectory: true)
            }
            self.maxTotalBytes = maxTotalBytes
        }

        /// A package's record once unpacked: the zip is gone, the files are
        /// in the package's directory.
        private struct PackageRecord: Codable, Equatable {
            let schema: String
            let kind: String
            let entry: String
            let messageId: String
        }

        private func recordURL(_ reference: Reference) -> URL { root.appendingPathComponent(reference.id + ".json") }
        private func packageDirectory(_ reference: Reference) -> URL {
            root.appendingPathComponent(reference.id, isDirectory: true)
        }

        /// The content already fetched for this reference, if any.
        func cached(_ reference: Reference) -> Content? {
            if reference.kind == .package {
                guard let data = try? Data(contentsOf: recordURL(reference)),
                      let record = try? JSONDecoder().decode(PackageRecord.self, from: data),
                      record.schema == DrelStoredContent.schema, record.kind == reference.kind.rawValue,
                      record.messageId == reference.id, DrelStoredContent.isValidEntry(record.entry) else { return nil }
                let directory = packageDirectory(reference)
                guard FileManager.default.fileExists(atPath: directory.appendingPathComponent(record.entry).path) else { return nil }
                return .package(directory: directory, entry: record.entry)
            }
            guard let plain = try? Data(contentsOf: recordURL(reference)),
                  let document = try? DrelStoredContent.document(plain: plain, for: reference) else { return nil }
            return content(document, kind: reference.kind)
        }

        /// Keeps what was opened. A package is unpacked into its own
        /// directory; its zip is not kept.
        func save(plain: Data, document: Document, for reference: Reference) throws -> Content {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            if reference.kind != .package {
                try plain.write(to: recordURL(reference), options: [.atomic])
                enforceLimit()
                return content(document, kind: reference.kind)
            }
            guard let zip = document.package else { throw OpenError.mismatch }
            let directory = packageDirectory(reference)
            try? FileManager.default.removeItem(at: directory)
            try DrelStoredContent.unpack(package: zip, into: directory)
            let entry = document.entry ?? "index.html"
            guard DrelStoredContent.isValidEntry(entry),
                  FileManager.default.fileExists(atPath: directory.appendingPathComponent(entry).path) else {
                try? FileManager.default.removeItem(at: directory)
                throw PackageError.missingEntry
            }
            let record = PackageRecord(
                schema: document.schema, kind: document.kind, entry: entry, messageId: document.messageId ?? reference.id)
            try JSONEncoder().encode(record).write(to: recordURL(reference), options: [.atomic])
            enforceLimit()
            return .package(directory: directory, entry: entry)
        }

        func remove(_ reference: Reference) {
            drop(reference.id)
        }

        /// Drops every content whose id is not in `ids`: a message that was
        /// deleted no longer references its content.
        func prune(keeping ids: Set<String>) {
            for id in kept where !ids.contains(id) { drop(id) }
        }

        /// Keeps the total under `maxTotalBytes`, the oldest content first.
        func enforceLimit() {
            let entries = kept
                .map { (id: $0, date: modified($0), bytes: bytes($0)) }
                .sorted { $0.date != $1.date ? $0.date < $1.date : $0.id < $1.id }
            var total = entries.reduce(0) { $0 + $1.bytes }
            for entry in entries where total > maxTotalBytes {
                drop(entry.id)
                total -= entry.bytes
            }
        }

        /// The ids that have a record here.
        private var kept: [String] {
            (try? FileManager.default.contentsOfDirectory(atPath: root.path))?
                .filter { $0.hasSuffix(".json") }
                .map { String($0.dropLast(5)) }
                .filter { !$0.isEmpty } ?? []
        }

        private func drop(_ id: String) {
            try? FileManager.default.removeItem(at: root.appendingPathComponent(id + ".json"))
            try? FileManager.default.removeItem(at: root.appendingPathComponent(id, isDirectory: true))
        }

        private func modified(_ id: String) -> Date {
            let url = root.appendingPathComponent(id + ".json")
            return (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        }

        /// The bytes one content takes: its record and, for a package, the
        /// files it was unpacked into.
        private func bytes(_ id: String) -> Int {
            let manager = FileManager.default
            var total = ((try? manager.attributesOfItem(atPath: root.appendingPathComponent(id + ".json").path)[.size]) as? NSNumber)?.intValue ?? 0
            let directory = root.appendingPathComponent(id, isDirectory: true)
            if let enumerator = manager.enumerator(at: directory, includingPropertiesForKeys: [.fileSizeKey]) {
                for case let file as URL in enumerator {
                    total += (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                }
            }
            return total
        }

        private func content(_ document: Document, kind: Kind) -> Content {
            // A package is never built here: its files are unpacked first.
            kind == .markdown ? .markdown(document.markdown ?? "") : .html(document.html ?? "")
        }
    }
}
