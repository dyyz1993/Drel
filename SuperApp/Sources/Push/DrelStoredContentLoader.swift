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

    /// Returns what is cached; otherwise fetches, opens and keeps it. The
    /// reader token travels in the query string, so the request follows no
    /// redirect.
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
        guard let gateway = configured ?? Self.gateway(),
              let url = fetchURL(for: reference, gateway: gateway) else {
            return .failure(.noGateway)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            return .failure(.offline)
        }
        guard let http = response as? HTTPURLResponse else { return .failure(.invalidContent) }
        switch http.statusCode {
        case 200:
            break
        case 401, 403:
            return .failure(.unauthorized)
        case 404, 410:
            return .failure(.gone)
        default:
            return .failure(.invalidContent)
        }
        guard data.count <= maxResponseBytes,
              let answer = try? JSONDecoder().decode(Answer.self, from: data),
              answer.schema == DrelStoredContent.schema, answer.id == reference.id else {
            return .failure(.invalidContent)
        }
        guard let key = privateKey ?? DrelStoredContent.privateKeyData() else { return .failure(.invalidContent) }
        let plain: Data
        do {
            plain = try DrelStoredContent.open(envelope: answer.envelope, privateKey: key, now: now)
        } catch DrelStoredContent.OpenError.expired {
            return .failure(.gone)
        } catch {
            return .failure(.invalidContent)
        }
        do {
            let document = try DrelStoredContent.document(plain: plain, for: reference)
            return .success(try store.save(plain: plain, document: document, for: reference))
        } catch is DrelStoredContent.PackageError {
            return .failure(.packageRejected)
        } catch {
            return .failure(.invalidContent)
        }
    }
}
