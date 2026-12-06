import CryptoKit
import Foundation

/// Removes secrets and media blobs from a bridge payload before it is logged.
enum SDKLabSanitizer {
    static let inlineRunLimit = 1024
    static let inlinePreviewChars = 64
    static let redacted = "[redacted]"

    private static let sensitiveKey = try! NSRegularExpression(
        pattern: "token|key|secret|password|authorization|cookie|grant", options: .caseInsensitive)
    private static let grantURL = try! NSRegularExpression(
        pattern: "^(https?://[^/\\s]+/(?:[^?#\\s]*/)?__grant)(\\?[^\\s]*)?$", options: [])
    private static let dataURL = try! NSRegularExpression(
        pattern: "^data:([\\w.+-]+/[\\w.+-]+);base64,(.*)$", options: [.dotMatchesLineSeparators])
    private static let textSecret = try! NSRegularExpression(
        pattern: "(\"?[\\w-]*(?:token|key|secret|password|authorization|cookie|grant)[\\w-]*\"?\\s*[:=]\\s*)\"(?:[^\"\\\\]|\\\\.)*\"",
        options: .caseInsensitive)

    static func isSensitiveKey(_ key: String) -> Bool {
        let range = NSRange(key.startIndex..., in: key)
        return sensitiveKey.firstMatch(in: key, options: [], range: range) != nil
    }

    /// Sanitizes any JSON value (returns a new value).
    static func redact(_ value: Any, key: String? = nil) -> Any {
        if let key, isSensitiveKey(key) { return redacted }
        if let dictionary = value as? [String: Any] {
            var result: [String: Any] = [:]
            for (childKey, child) in dictionary { result[childKey] = redact(child, key: childKey) }
            return result
        }
        if let array = value as? [Any] { return array.map { redact($0) } }
        if let string = value as? String { return compact(string) }
        return value
    }

    /// Rewrites one string value: grant URLs lose their query, data URLs and
    /// long unbroken runs (base64 and friends) keep only a short preview.
    static func compact(_ string: String) -> String {
        let full = NSRange(string.startIndex..., in: string)
        if let match = grantURL.firstMatch(in: string, options: [], range: full) {
            let base = NSString(string: string).substring(with: match.range(at: 1))
            return match.range(at: 2).location == NSNotFound ? base : "\(base)?[query omitted]"
        }
        if let match = dataURL.firstMatch(in: string, options: [], range: full) {
            let ns = NSString(string: string)
            let header = ns.substring(with: match.range(at: 1))
            let body = ns.substring(with: match.range(at: 2))
            let preview = body.prefix(inlinePreviewChars)
            let omitted = body.utf8.count - preview.utf8.count
            return "data:\(header);base64,\(preview)…[省略 \(omitted) 字节]"
        }
        return compactLongRuns(string)
    }

    /// Linear scan: replaces every unbroken `[A-Za-z0-9+/=_-]` run longer than
    /// `inlineRunLimit` with a short preview (a regex backtracks badly here).
    private static func compactLongRuns(_ string: String) -> String {
        var result = String()
        var run = String()
        var changed = false
        func flush() {
            if run.utf8.count > inlineRunLimit {
                let preview = run.prefix(inlinePreviewChars)
                result += "\(preview)…[省略 \(run.utf8.count - preview.utf8.count) 字节]"
                changed = true
            } else {
                result += run
            }
            run = ""
        }
        for scalar in string.unicodeScalars {
            if isRunScalar(scalar) { run.unicodeScalars.append(scalar) } else { flush(); result.unicodeScalars.append(scalar) }
        }
        flush()
        return changed ? result : string
    }

    private static func isRunScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "A"..."Z", "a"..."z", "0"..."9", "+", "/", "=", "_", "-": return true
        default: return false
        }
    }

    /// Full pipeline for a raw payload string: JSON-aware when possible,
    /// regex-based otherwise. Returns the sanitized text.
    static func sanitize(_ text: String) -> String {
        if let data = text.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
           let sanitized = try? JSONSerialization.data(
                withJSONObject: redact(object), options: [.sortedKeys]) {
            return SDKLabJSONNumberFormat.shortestRoundTrip(String(decoding: sanitized, as: UTF8.self))
        }
        // The key/value regex backtracks quadratically on long unbroken text,
        // so only lines that carry a quoted value and a sensitive keyword run
        // through it.
        var lines = text.components(separatedBy: "\n")
        for index in lines.indices where Self.mayHoldSecret(lines[index]) {
            let line = lines[index]
            lines[index] = textSecret.stringByReplacingMatches(
                in: line, options: [], range: NSRange(line.startIndex..., in: line), withTemplate: "$1\"\(redacted)\"")
        }
        return lines.joined(separator: "\n")
    }

    private static func mayHoldSecret(_ line: String) -> Bool {
        guard line.contains("\"") else { return false }
        let lowered = line.lowercased()
        return ["token", "key", "secret", "password", "authorization", "cookie", "grant"].contains { lowered.contains($0) }
    }
}

/// Caps a sanitized payload at a byte budget (default 16 KB): keeps the head
/// and tail and replaces the middle with an omission marker.
struct SDKLabPayloadLimiter {
    static let defaultLimit = 16 * 1024
    static let allowedRange = (4 * 1024)...(64 * 1024)
    static let tailBytes = 2 * 1024

    let limitBytes: Int

    init(limitBytes: Int = SDKLabPayloadLimiter.defaultLimit) {
        self.limitBytes = min(max(limitBytes, SDKLabPayloadLimiter.allowedRange.lowerBound), SDKLabPayloadLimiter.allowedRange.upperBound)
    }

    struct Output {
        let payload: String
        let originalBytes: Int
        let sha256: String
        let truncated: Bool
    }

    func process(_ raw: String) -> Output {
        let originalBytes = raw.utf8.count
        let digest = SDKLabDigest.sha256(raw)
        let sanitized = SDKLabSanitizer.sanitize(raw)
        let bytes = Array(sanitized.utf8)
        guard bytes.count > limitBytes else {
            return Output(payload: sanitized, originalBytes: originalBytes, sha256: digest, truncated: false)
        }
        let tail = min(SDKLabPayloadLimiter.tailBytes, limitBytes / 2)
        let head = limitBytes - tail
        let omitted = bytes.count - head - tail
        let marker = "…[省略 \(omitted) 字节]…"
        let payload = Self.boundarySafe(bytes[0..<head]) + "\n" + marker + "\n" + Self.boundarySafe(bytes[(bytes.count - tail)...])
        return Output(payload: payload, originalBytes: originalBytes, sha256: digest, truncated: true)
    }

    /// Cuts a UTF-8 byte slice back to a character boundary.
    private static func boundarySafe<S: Sequence>(_ slice: S) -> String where S.Element == UInt8 {
        var bytes = Array(slice)
        while let first = bytes.first, first & 0xC0 == 0x80 { bytes.removeFirst() }
        while let last = bytes.last, last & 0xC0 == 0x80 { bytes.removeLast() }
        if let last = bytes.last, last >= 0xC0 { bytes.removeLast() }
        return String(decoding: bytes, as: UTF8.self)
    }
}

enum SDKLabDigest {
    static func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
