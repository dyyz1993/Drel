import Foundation
import WebBridgeKit

/// Fetches what a message references, opens it and keeps it (ADR-0008).
enum DrelStoredContentLoader {

    enum Failure: Error, Equatable {
        /// No self-hosted gateway is configured, or it has no reader token.
        case noGateway
        /// The gateway could not be reached and nothing is cached yet.
        case offline
        /// The gateway no longer has it, or it expired there.
        case gone
        /// The gateway did not accept this phone's reader token.
        case unauthorized
        /// What came back is not what the reference announced.
        case invalidContent
        /// The package broke the rules a published offline app follows.
        case packageRejected
        /// The gateway's answer is larger than a content can be.
        case tooLarge
    }

    struct Gateway: Equatable {
        let baseURL: URL
        let readerToken: String
    }

    /// One content is at most 64 MiB before sealing; the answer carries its
    /// envelope base64 inside JSON, so three times that is the ceiling.
    static let maxResponseBytes = 192 * 1024 * 1024

    /// The gateway a reference is fetched from: the configured self-hosted
    /// server with its reader token — issued with the registration by the Go
    /// relay, or riding in the private gateway's catalog path.
    static func gateway() -> Gateway? {
        guard let configuration = SelfHostedPushConfiguration.load(),
              let base = URL(string: configuration.serverURL) else { return nil }
        if let reader = configuration.readerToken, SelfHostedPushDescriptor.isURLToken(reader) {
            return Gateway(baseURL: base, readerToken: reader)
        }
        if let gateway = HTMLAppGatewayRegistry(officialGateway: DrelGatewayConfiguration.official).activeGateway(),
           gateway.baseURL == configuration.serverURL,
           let reader = URLComponents(string: gateway.manifestPath)?.queryItems?
               .first(where: { $0.name == "reader" })?.value,
           SelfHostedPushDescriptor.isURLToken(reader) {
            return Gateway(baseURL: base, readerToken: reader)
        }
        return nil
    }

    /// The path comes from the reference's id and the origin from the
    /// configured server, so nothing in a notification picks the host.
    static func fetchURL(for reference: DrelStoredContent.Reference, gateway: Gateway) -> URL? {
        var components = URLComponents()
        components.scheme = gateway.baseURL.scheme
        components.host = gateway.baseURL.host
        components.port = gateway.baseURL.port
        components.path = reference.fetchPath
        components.queryItems = [URLQueryItem(name: "reader", value: gateway.readerToken)]
        return components.url
    }

    private struct Answer: Decodable {
        let schema: String
        let id: String
        let envelope: String
    }

    /// The downloads under way; see `Downloads`.
    private static let downloads = Downloads()

    /// Where a fetch keeps what it gets, how it talks to the gateway, and
    /// with what it opens the answer.
    fileprivate struct Ask {
        let store: DrelStoredContent.Store
        let session: URLSession
        let gateway: Gateway?
        let privateKey: Data?
        let maxBytes: Int
        let now: Date
    }

    /// Returns what is cached; otherwise fetches, opens and keeps it. The
    /// reader token travels in the query string, so the request follows no
    /// redirect. The answer is read as it comes and abandoned at `maxBytes`,
    /// so a gateway that sends more than a content can be never has the
    /// phone hold it.
    ///
    /// One download serves every screen that asks: a second screen opened
    /// while the first still waits gets the same answer, and the download
    /// goes on after the screen that started it is closed. On a slow link a
    /// long content takes seconds; closing the message and opening it again
    /// used to cancel the download and start it over.
    static func load(
        _ reference: DrelStoredContent.Reference,
        store: DrelStoredContent.Store = DrelStoredContent.Store(),
        session: URLSession = PrivateAppPairing.session,
        gateway configured: Gateway? = nil,
        privateKey: Data? = nil,
        maxBytes: Int = maxResponseBytes,
        now: Date = Date()
    ) async -> Result<DrelStoredContent.Content, Failure> {
        if let cached = store.cached(reference) { return .success(cached) }
        let ask = Ask(
            store: store, session: session, gateway: configured,
            privateKey: privateKey, maxBytes: maxBytes, now: now)
        let download = downloads.task(for: Downloads.Key(reference: reference, ask: ask)) {
            await fetch(reference, ask)
        }
        return await download.value
    }

    /// Everything of `load` after the cache: asks the gateway, opens and
    /// keeps.
    private static func fetch(
        _ reference: DrelStoredContent.Reference, _ ask: Ask
    ) async -> Result<DrelStoredContent.Content, Failure> {
        guard let gateway = ask.gateway ?? Self.gateway(),
              let url = fetchURL(for: reference, gateway: gateway) else {
            return .failure(.noGateway)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await ask.session.bytes(for: request)
        } catch {
            return .failure(.offline)
        }
        guard let http = response as? HTTPURLResponse else {
            bytes.task.cancel()
            return .failure(.invalidContent)
        }
        let refusal: Failure?
        switch http.statusCode {
        case 200:
            refusal = nil
        case 401, 403:
            refusal = .unauthorized
        case 404, 410:
            refusal = .gone
        default:
            refusal = .invalidContent
        }
        if let refusal {
            // Nothing here is worth reading; the gateway is not left sending it.
            bytes.task.cancel()
            return .failure(refusal)
        }
        let data: Data
        do {
            data = try await Self.read(bytes, maxBytes: ask.maxBytes)
        } catch let failure as Failure {
            return .failure(failure)
        } catch {
            return .failure(.offline)
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data),
              answer.schema == DrelStoredContent.schema, answer.id == reference.id else {
            return .failure(.invalidContent)
        }
        guard let key = ask.privateKey ?? DrelStoredContent.privateKeyData() else { return .failure(.invalidContent) }
        let plain: Data
        do {
            plain = try DrelStoredContent.open(envelope: answer.envelope, privateKey: key, now: ask.now)
        } catch DrelStoredContent.OpenError.expired {
            return .failure(.gone)
        } catch {
            return .failure(.invalidContent)
        }
        do {
            let document = try DrelStoredContent.document(plain: plain, for: reference)
            return .success(try ask.store.save(plain: plain, document: document, for: reference))
        } catch is DrelStoredContent.PackageError {
            return .failure(.packageRejected)
        } catch {
            return .failure(.invalidContent)
        }
    }

    /// The whole answer when it is no larger than `maxBytes`; tooLarge as
    /// soon as one more byte arrives, with the request cancelled so the
    /// gateway is not left sending. Anything else that stops the reading
    /// before the end is thrown.
    private static func read(_ bytes: URLSession.AsyncBytes, maxBytes: Int) async throws -> Data {
        var data = Data()
        for try await byte in bytes {
            if data.count == maxBytes {
                bytes.task.cancel()
                throw Failure.tooLarge
            }
            data.append(byte)
        }
        return data
    }
}

private typealias DownloadResult = Result<DrelStoredContent.Content, DrelStoredContentLoader.Failure>

private extension DrelStoredContentLoader {

    /// The downloads under way, keyed by content, session and cache: only
    /// asks that lead to the same place share one. The task is detached, so
    /// closing a message cancels that screen's wait, not the download.
    final class Downloads: @unchecked Sendable {
        struct Key: Hashable {
            let id: String
            let session: ObjectIdentifier
            let directory: String
            let maxBytes: Int

            fileprivate init(reference: DrelStoredContent.Reference, ask: Ask) {
                id = reference.id
                session = ObjectIdentifier(ask.session)
                directory = ask.store.root.path
                maxBytes = ask.maxBytes
            }
        }

        private struct Entry {
            let token: UUID
            let task: Task<DownloadResult, Never>
        }

        private let lock = NSLock()
        private var running: [Key: Entry] = [:]

        func task(for key: Key, make: @escaping @Sendable () async -> DownloadResult) -> Task<DownloadResult, Never> {
            lock.lock()
            defer { lock.unlock() }
            if let entry = running[key] { return entry.task }
            let token = UUID()
            let task = Task.detached(priority: .userInitiated) { [self] in
                // Off the list before the answer is out, so what is asked
                // afterwards starts a download of its own.
                defer { forget(key, token) }
                return await make()
            }
            running[key] = Entry(token: token, task: task)
            return task
        }

        private func forget(_ key: Key, _ token: UUID) {
            lock.lock()
            defer { lock.unlock() }
            if running[key]?.token == token { running[key] = nil }
        }
    }
}
