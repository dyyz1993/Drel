import Foundation

/// Rewrites the number tokens of a JSON document to the shortest text that
/// parses back to the very same Double.
///
/// The page serializes a call with `JSON.stringify`, which already prints the
/// shortest form (`0.1`). The host then parses and re-serializes the payload
/// for the log and the 入参 / 出参 cards, and iOS 18's `JSONSerialization`
/// prints that value as `0.10000000000000001`. This scanner puts the shortest
/// form back, so the developer reads the same number the page sent.
///
/// Only number tokens outside strings are touched: digits inside a string
/// value (a URL, a version, an id) and inside a key keep their exact text.
/// An integer token is already exact and shortest, so it is never reformatted
/// — that is what keeps integers beyond Double precision (`9007199254740993`)
/// intact.
enum SDKLabJSONNumberFormat {
    private static let quote: UInt8 = 0x22
    private static let backslash: UInt8 = 0x5C
    private static let minus: UInt8 = 0x2D
    private static let zero: UInt8 = 0x30
    private static let nine: UInt8 = 0x39
    private static let dot: UInt8 = 0x2E
    private static let exponent: Set<UInt8> = [0x45, 0x65]
    private static let sign: Set<UInt8> = [0x2B, 0x2D]

    static func shortestRoundTrip(_ json: String) -> String {
        let bytes = Array(json.utf8)
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count)
        var index = 0
        var inString = false
        var escaped = false
        while index < bytes.count {
            let byte = bytes[index]
            if inString {
                output.append(byte)
                if escaped {
                    escaped = false
                } else if byte == backslash {
                    escaped = true
                } else if byte == quote {
                    inString = false
                }
                index += 1
                continue
            }
            if byte == quote {
                inString = true
                output.append(byte)
                index += 1
                continue
            }
            guard byte == minus || (zero...nine).contains(byte) else {
                output.append(byte)
                index += 1
                continue
            }
            let start = index
            index += 1
            while index < bytes.count, isNumberByte(bytes[index]) {
                index += 1
            }
            output += canonicalToken(bytes[start..<index])
        }
        return String(bytes: output, encoding: .utf8) ?? json
    }

    private static func isNumberByte(_ byte: UInt8) -> Bool {
        (zero...nine).contains(byte) || byte == dot || exponent.contains(byte) || sign.contains(byte)
    }

    /// A plain integer stays as written. Anything with a fraction or an
    /// exponent is printed by Swift's shortest-round-trip formatter, and kept
    /// only when that text parses back to the identical Double.
    private static func canonicalToken(_ token: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
        guard let text = String(bytes: token, encoding: .utf8) else { return token }
        let isPlainInteger = text.utf8.allSatisfy { $0 == minus || ($0 >= zero && $0 <= nine) }
        if isPlainInteger { return token }
        guard let value = Double(text) else { return token }
        let shortest = "\(value)"
        guard let parsed = Double(shortest), parsed.bitPattern == value.bitPattern else { return token }
        return Array(shortest.utf8)[...]
    }
}
