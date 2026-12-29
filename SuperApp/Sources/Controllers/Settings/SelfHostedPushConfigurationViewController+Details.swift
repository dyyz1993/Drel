import Foundation
import WebBridgeKit

// Sender configuration includes public endpoints and the push capability.
// The independent MCP publishing token never reaches the phone.
extension SelfHostedPushConfigurationViewController {
    func statusText(for configuration: SelfHostedPushConfiguration) -> String {
        let serverURL = configuration.serverURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        switch configuration.resolvedRelayKind {
        case .selfHostedDirect:
            let gateway = configuration.appGatewayID == nil ? "" : "\n已配对离线应用网关。请在部署页复制 MCP 发布配置。"
            return "已连接：\(configuration.name)\n\(serverURL)\(gateway)\n直接推送地址：\(serverURL)/\(configuration.deviceKey)\n高隐私发送：先从 /self-hosted/recipients/<deviceKey> 获取公开密钥，再向 /push 发送 drelEnvelope。"
        case .managedEncrypted:
            let recipient = absoluteEndpoint(
                configuration.recipientPath, configuration: configuration) ?? "（服务未提供）"
            let delivery = absoluteEndpoint(
                configuration.deliveryPath, configuration: configuration) ?? "（服务未提供）"
            return "已连接：\(configuration.name)\n\(serverURL)\n托管加密推送：发送端先从 \(recipient) 获取本机公开密钥，再仅向 \(delivery) 发送 drelEnvelope。正文仅在本机解密。"
        }
    }

    func developerConfiguration(
        for configuration: SelfHostedPushConfiguration,
        serverURL: String
    ) -> [String: String] {
        var payload: [String: String] = [
            "server": serverURL,
            "deviceKey": configuration.deviceKey,
            "mode": configuration.resolvedRelayKind.rawValue,
            "envelopeSchema": configuration.envelopeSchema ?? SelfHostedPushCrypto.schema
        ]
        switch configuration.resolvedRelayKind {
        case .selfHostedDirect:
            if configuration.appGatewayID != nil {
                payload["mcpEndpoint"] = "\(serverURL)/mcp"
            }
            payload["directPushURL"] = "\(serverURL)/\(configuration.deviceKey)"
            payload["recipientEndpoint"] = "\(serverURL)/self-hosted/recipients/\(configuration.deviceKey)"
            payload["pushEndpoint"] = "\(serverURL)/push"
            payload["pullEndpoint"] = absoluteEndpoint(configuration.pullPath, configuration: configuration)
            payload["waitEndpoint"] = absoluteEndpoint(configuration.waitPath, configuration: configuration)
        case .managedEncrypted:
            if let recipient = absoluteEndpoint(configuration.recipientPath, configuration: configuration) {
                payload["recipientEndpoint"] = recipient
            }
            if let delivery = absoluteEndpoint(configuration.deliveryPath, configuration: configuration) {
                payload["deliveryEndpoint"] = delivery
            }
        }
        return payload
    }

    private func absoluteEndpoint(
        _ path: String?, configuration: SelfHostedPushConfiguration
    ) -> String? {
        guard let path else { return nil }
        let resolvedPath = path.replacingOccurrences(of: "{deviceKey}", with: configuration.deviceKey)
        return try? SelfHostedPushConfiguration.endpointURL(
            serverURL: configuration.serverURL,
            path: resolvedPath
        ).absoluteString
    }
}
