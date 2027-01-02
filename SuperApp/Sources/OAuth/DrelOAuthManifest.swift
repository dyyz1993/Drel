import Foundation
import WebBridgeKit

public enum DrelOAuthManifestValidationError: Error, Equatable {
    case unsupportedSchemaVersion
    case invalidProvider
    case invalidClientID
    case invalidAuthorizationBaseURL
    case invalidResourceOrigin
    case invalidPathPrefix
    case invalidScope(String)
    case invalidRefreshPolicy
    case forbiddenScope(String)
    case resourceOriginNotInAllowedOrigins
}

public struct DrelOAuthRefreshPolicy: Codable, Equatable, Sendable {
    public let idleTimeoutSeconds: Int
    public let absoluteLifetimeSeconds: Int
    public let rotateOnRefresh: Bool
}

public struct DrelOAuthManifestAuthorization: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let provider: String
    public let clientId: String
    public let resource: DrelOAuthResourceDeclaration
    public let scopes: [String]
    public let refreshPolicy: DrelOAuthRefreshPolicy
}

public struct DrelOAuthResourceDeclaration: Codable, Equatable, Sendable {
    public let baseURL: String
    public let pathPrefix: String
}

public struct DrelOAuthValidatedManifest: Equatable, Sendable {
    public let appID: String
    public let startURL: String
    public let authorization: DrelOAuthManifestAuthorization
    public let resourceOrigin: String
    public let scopes: Set<DrelOAuthScope>

    public static let provider = "drel-device-grant-v1"
    static let neverGrantedByDefault = ["settings.write", "providers.write", "admin", "deploy"]
}

public enum DrelOAuthManifestValidator {
    public static func validate(
        rawManifestData: Data,
        allowedOrigins: [String],
        trustedAppID: String
    ) throws -> DrelOAuthValidatedManifest {
        struct SignedEnvelope: Codable {
            let appId: String
            let startURL: String
            let allowedOrigins: [String]
            let authorization: DrelOAuthManifestAuthorization?
        }

        let manifest = try JSONDecoder().decode(SignedEnvelope.self, from: rawManifestData)
        guard manifest.appId == trustedAppID else {
            throw DrelOAuthError.manifestInvalid(.invalidClientID)
        }
        guard let authorization = manifest.authorization else {
            throw DrelOAuthError.manifestMissing
        }
        return try validate(
            authorization: authorization,
            startURL: manifest.startURL,
            allowedOrigins: allowedOrigins,
            trustedAppID: trustedAppID
        )
    }

    public static func validate(
        authorization: DrelOAuthManifestAuthorization,
        startURL: String,
        allowedOrigins: [String],
        trustedAppID: String
    ) throws -> DrelOAuthValidatedManifest {
        guard authorization.schemaVersion == "1" else {
            throw DrelOAuthError.manifestInvalid(.unsupportedSchemaVersion)
        }
        guard authorization.provider == DrelOAuthValidatedManifest.provider else {
            throw DrelOAuthError.manifestInvalid(.invalidProvider)
        }
        guard isValidHostID(authorization.clientId), authorization.clientId == trustedAppID else {
            throw DrelOAuthError.manifestInvalid(.invalidClientID)
        }
        guard let resourceURL = URL(string: authorization.resource.baseURL),
              resourceURL.scheme?.lowercased() == "https",
              let host = resourceURL.host, !host.isEmpty,
              resourceURL.path.isEmpty || resourceURL.path == "/",
              resourceURL.query == nil,
              resourceURL.fragment == nil else {
            throw DrelOAuthError.manifestInvalid(.invalidResourceOrigin)
        }
        guard authorization.resource.pathPrefix.hasPrefix("/"),
              !authorization.resource.pathPrefix.contains("//"),
              !authorization.resource.pathPrefix.contains(".."),
              authorization.resource.pathPrefix.hasSuffix("/") else {
            throw DrelOAuthError.manifestInvalid(.invalidPathPrefix)
        }

        let scopeNames = Set(authorization.scopes)
        guard scopeNames.count == authorization.scopes.count else {
            throw DrelOAuthError.manifestInvalid(.invalidScope("duplicate"))
        }
        let scopes = try Set(authorization.scopes.map(DrelOAuthScope.init))
        for forbidden in scopeNames where DrelOAuthValidatedManifest.neverGrantedByDefault.contains(forbidden) {
            throw DrelOAuthError.manifestInvalid(.forbiddenScope(forbidden))
        }

        guard authorization.refreshPolicy.idleTimeoutSeconds > 0,
              authorization.refreshPolicy.absoluteLifetimeSeconds >= authorization.refreshPolicy.idleTimeoutSeconds else {
            throw DrelOAuthError.manifestInvalid(.invalidRefreshPolicy)
        }

        let port = resourceURL.port.map { ":\($0)" } ?? ""
        let resourceOrigin = "https://\(host.lowercased())\(port)"
        let allowedCanonicalOrigins = allowedOrigins.compactMap(HTMLAppOrigin.canonicalDeclaredOrigin)
        guard !allowedOrigins.isEmpty,
              allowedCanonicalOrigins.count == allowedOrigins.count,
              allowedCanonicalOrigins.contains(resourceOrigin) else {
            throw DrelOAuthError.manifestInvalid(.resourceOriginNotInAllowedOrigins)
        }
        return DrelOAuthValidatedManifest(
            appID: trustedAppID,
            startURL: startURL,
            authorization: authorization,
            resourceOrigin: resourceOrigin,
            scopes: scopes
        )
    }

    /// What lies before `?` must stay under the declared prefix, read as sent or
    /// percent-decoded. A query is allowed (an API takes its arguments there) but
    /// may not carry a credential: a URL reaches server and proxy logs, so a token,
    /// a secret or a password travels only in the headers the broker adds.
    public static func isAuthorizedPath(_ path: String, manifest: DrelOAuthValidatedManifest) -> Bool {
        guard !path.contains("#"),
              path.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7f }) else { return false }
        let pieces = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let pathname = String(pieces[0])
        guard pathname.hasPrefix(manifest.authorization.resource.pathPrefix),
              pathname.count > 1,
              !escapesPathPrefix(pathname) else { return false }
        guard pieces.count > 1 else { return true }
        return queryCarriesNoCredential(String(pieces[1]))
    }

    private static func escapesPathPrefix(_ pathname: String) -> Bool {
        func escapes(_ reading: String) -> Bool {
            reading.contains("//") || reading.contains("..") || reading.contains("\\")
                || reading.contains("?") || reading.contains("#")
        }
        guard !escapes(pathname), let decoded = pathname.removingPercentEncoding, !escapes(decoded) else {
            return true
        }
        return false
    }

    private static func queryCarriesNoCredential(_ query: String) -> Bool {
        guard !query.isEmpty else { return false }
        for pair in query.split(separator: "&", omittingEmptySubsequences: true) {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let names = parameterNameReadings(String(parts[0])),
                  let value = formDecoded(parts.count > 1 ? String(parts[1]) : "") else {
                return false
            }
            if names.contains(where: { isCredentialParameter($0, value) }) { return false }
        }
        return true
    }

    private static func formDecoded(_ raw: String) -> String? {
        raw.replacingOccurrences(of: "+", with: " ").removingPercentEncoding
    }

    /// As sent, decoded once, decoded twice: every way a server could read the name.
    private static func parameterNameReadings(_ raw: String) -> [String]? {
        var readings = [raw.lowercased()]
        guard let once = formDecoded(raw) else { return nil }
        readings.append(once.lowercased())
        if let twice = once.removingPercentEncoding { readings.append(twice.lowercased()) }
        return readings
    }

    /// A paging cursor named like a token (`pageToken`, `next_token`) is not one.
    private static func isCredentialParameter(_ name: String, _ value: String) -> Bool {
        let named = ["t", "assertion", "password", "passwd", "apikey", "api_key", "api-key", "device_key"]
        if named.contains(name) || name.hasSuffix("secret") { return true }
        return name.contains("token") && !value.isEmpty && !name.hasPrefix("page") && !name.hasPrefix("next")
    }

    static func isValidHostID(_ value: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        return !value.isEmpty && value.count <= 128 && value.unicodeScalars.allSatisfy(allowed.contains)
    }
}

public enum DrelOAuthTrustedManifestReader {
    public static func validatedManifest(
        appID: String,
        trustRegistry: HTMLAppTrustRegistry,
        storage: HTMLAppRuntimeStorage = HTMLAppUserDefaultsStorage(),
        authorizationGatewayKey: String? = nil
    ) throws -> DrelOAuthValidatedManifest {
        guard let trustedManifest = trustRegistry.manifest(for: appID) else {
            throw DrelOAuthError.manifestMissing
        }
        let gatewayKey = authorizationGatewayKey ?? DrelOAuthGatewayAuthorizationStore.defaultGatewayKey()
        guard let authorization = try DrelOAuthAuthorizationSnapshotStore(
            storage: storage
        ).authorization(
            gatewayKey: gatewayKey,
            appID: appID,
            trustedManifest: trustedManifest
        ) else {
            throw DrelOAuthError.manifestMissing
        }
        return try DrelOAuthManifestValidator.validate(
            authorization: authorization,
            startURL: trustedManifest.startURL,
            allowedOrigins: trustedManifest.allowedOrigins,
            trustedAppID: appID
        )
    }
}

enum DrelOAuthGatewayAuthorizationStore {
    static func defaultGatewayKey() -> String {
        guard let gateway = HTMLAppGatewayRegistry(
            officialGateway: DrelGatewayConfiguration.official
        ).activeGateway() else { return "" }
        return DrelOAuthGatewayAuthorizationIntegration.authorizationGatewayKey(gateway)
    }
}
