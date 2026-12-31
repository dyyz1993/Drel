import Foundation
import WebBridgeKit

/// The reader capability comes from a one-time ticket exchange, never from
/// the QR itself. Keep the validation report in this individual scan until
/// registration succeeds. A cancelled or failed scan cannot change trust.
final class PrivateAppPairing {
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    static let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)

    private static func service() -> DrelOAuthGatewayAuthorizationIntegration {
        let runtime = HTMLAppRuntimeCenter.shared
        return DrelOAuthGatewayAuthorizationIntegration(
            gatewayRegistry: HTMLAppGatewayRegistry(officialGateway: DrelGatewayConfiguration.official),
            trustRegistry: runtime.trustRegistry,
            permissionLedger: runtime.permissionLedger
        )
    }

    private lazy var onboarding = PrivateAppPairing.service()
    private var report: HTMLAppGatewayValidationReport?

    func prepare(
        payload: String,
        descriptor: SelfHostedPushDescriptor,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        guard let path = descriptor.gatewayPath else {
            completion(.success(""))
            return
        }
        do {
            let parsed = try SelfHostedPushConfiguration.parseImport(payload)
            try descriptor.validate(for: parsed)
            guard let token = parsed.pairingToken else { throw SelfHostedPushConfiguration.ImportError.invalidDescriptor }
            let url = try SelfHostedPushConfiguration.endpointURL(serverURL: descriptor.publicBaseURL, path: path)
            var request = URLRequest(url: url, timeoutInterval: 10)
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            Self.session.dataTask(with: request) { data, response, _ in
                do {
                    guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                          http.url == url, let data, data.count <= 8192 else {
                        throw SelfHostedPushConfiguration.ImportError.invalidDescriptor
                    }
                    let gateway = try JSONDecoder().decode(HTMLAppGatewayConfiguration.self, from: data)
                    try descriptor.validateGateway(gateway, for: parsed)
                    self.onboarding.validate(gateway) { result in
                        completion(result.flatMap { report in
                            guard report.manifests.isEmpty else {
                                return .failure(SelfHostedPushConfiguration.ImportError.invalidDescriptor)
                            }
                            self.report = report
                            return .success("""
                            \(path) · /health · /api/v1/html-apps
                            签名公钥已匹配配对码，已验证新目录。
                            \(gateway.id)
                            将切换推送通道和应用网关。原网关的应用权限不会沿用。安装应用仍需确认。

                            """)
                        })
                    }
                } catch { completion(.failure(error)) }
            }.resume()
        } catch { completion(.failure(error)) }
    }

    func activate(for configuration: SelfHostedPushConfiguration) throws {
        guard let report, report.gateway.id == configuration.appGatewayID,
              report.gateway.baseURL == configuration.serverURL,
              SelfHostedPushConfiguration.load() == configuration else {
            throw SelfHostedPushConfiguration.ImportError.invalidDescriptor
        }
        try onboarding.activate(report)
        HTMLAppRuntimeCenter.shared.gatewayIdentity = "\(report.gateway.id)#\(report.publicKeyID ?? "unsigned")"
        let channels = DrelPushChannelStore.shared
        if let channel = channels.channels(officialPushURL: "").first(where: { $0.kind == .selfHosted }) {
            channels.select(channel)
        }
    }

    static func removeGateway(for configuration: SelfHostedPushConfiguration) throws {
        guard let id = configuration.appGatewayID else { return }
        let registry = HTMLAppGatewayRegistry(officialGateway: DrelGatewayConfiguration.official)
        guard registry.allGateways().contains(where: { $0.id == id && $0.baseURL == configuration.serverURL }) else { return }
        try service().removeGateway(id: id)
        if let active = registry.activeGateway() {
            HTMLAppRuntimeCenter.shared.gatewayIdentity = "\(active.id)#\(active.publicKeyID ?? "unsigned")"
        } else {
            HTMLAppRuntimeCenter.shared.gatewayIdentity = ""
        }
        DrelPushChannelStore.shared.selectChannelForMessageChannel("apns")
    }
}
