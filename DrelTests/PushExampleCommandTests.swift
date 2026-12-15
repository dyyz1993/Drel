import XCTest
@testable import Drel

/// The usage sheet's samples are copied verbatim into a terminal, and its
/// test send must prove exactly the posture the user sees.
final class PushExampleCommandTests: XCTestCase {
    private let pushURL = "https://api.drel.app/abcdef123456"

    // MARK: Samples are valid shell input

    func testGetSampleCarriesNoBareSpaceOrUnencodedCharacter() {
        let command = PushExampleCommand.command(.get, pushURL: pushURL)
        XCTAssertTrue(command.hasPrefix("curl '"), command)
        XCTAssertTrue(command.hasSuffix("'"), command)
        let url = String(command.dropFirst("curl '".count).dropLast())
        XCTAssertEqual(url, "\(pushURL)/Build%20ready/Open%20Drel?group=Drel")
        XCTAssertNil(url.rangeOfCharacter(from: .whitespacesAndNewlines), "a bare space makes curl reject the URL")
        XCTAssertTrue(url.allSatisfy(\.isASCII), command)
    }

    func testEncodedLeavesOnlyUnreservedCharactersAndRoundTrips() {
        let original = "打开 Drel/详情?x=1&y=2#z"
        let encoded = PushExampleCommand.encoded(original)
        XCTAssertTrue(encoded.allSatisfy { $0.isASCII }, encoded)
        XCTAssertTrue(
            encoded.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "-._~%".unicodeScalars.contains($0) },
            encoded
        )
        XCTAssertFalse(encoded.contains(" "), encoded)
        XCTAssertEqual(encoded.removingPercentEncoding, original)
    }

    func testFormAndJSONSamplesKeepTheirReadableText() {
        // curl posts -d bytes as-is, so the sample shows the readable form.
        XCTAssertTrue(PushExampleCommand.command(.post, pushURL: pushURL).contains("-d 'body=推送内容&group=Drel&copy=复制'"))
        XCTAssertTrue(PushExampleCommand.command(.json, pushURL: pushURL).contains("-H 'Content-Type: application/json; charset=utf-8'"))
    }

    // MARK: MCP address

    func testMCPURLDerivesFromThePushAddress() {
        XCTAssertEqual(PushExampleCommand.mcpURL(for: "https://api.drel.app/key123"), "https://api.drel.app/mcp/key123")
        XCTAssertEqual(PushExampleCommand.mcpURL(for: "https://push.example.com:8443/key-_x/"), "https://push.example.com:8443/mcp/key-_x")
        XCTAssertNil(PushExampleCommand.mcpURL(for: "https://api.drel.app"), "no key in the address")
        XCTAssertNil(PushExampleCommand.mcpURL(for: ""), "empty address")
    }

    func testMCPSampleCarriesTheClaudeCommandAndTheGenericClientConfig() {
        let command = PushExampleCommand.command(.mcp, pushURL: pushURL)
        XCTAssertTrue(command.contains("claude mcp add drel --transport http 'https://api.drel.app/mcp/abcdef123456'"), command)
        XCTAssertTrue(command.contains("\"url\": \"https://api.drel.app/mcp/abcdef123456\""), command)
        XCTAssertFalse(command.contains(pushURL + "/"), "the MCP address is not the push address with a suffix")
    }

    // MARK: The test send proves the posture the sample shows

    func testRequestBuildsThePostureTheSampleShows() throws {
        let get = try XCTUnwrap(PushExampleCommand.request(.get, pushURL: pushURL))
        XCTAssertEqual(get.url?.absoluteString, "\(pushURL)/Build%20ready/Open%20Drel?group=Drel")
        XCTAssertEqual(get.httpMethod, "GET")

        let post = try XCTUnwrap(PushExampleCommand.request(.post, pushURL: pushURL))
        XCTAssertEqual(post.httpMethod, "POST")
        XCTAssertEqual(post.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded")
        XCTAssertEqual(String(data: try XCTUnwrap(post.httpBody), encoding: .utf8)?.removingPercentEncoding, "body=推送内容&group=Drel&copy=复制")

        let json = try XCTUnwrap(PushExampleCommand.request(.json, pushURL: pushURL))
        XCTAssertEqual(json.httpMethod, "POST")
        XCTAssertEqual(json.value(forHTTPHeaderField: "Content-Type"), "application/json; charset=utf-8")
        let jsonObject = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(json.httpBody)) as? [String: String])
        XCTAssertEqual(jsonObject["title"], "构建完成")
        XCTAssertEqual(jsonObject["group"], "Drel")

        let mcp = try XCTUnwrap(PushExampleCommand.request(.mcp, pushURL: pushURL))
        XCTAssertEqual(mcp.url?.absoluteString, "https://api.drel.app/mcp/abcdef123456")
        XCTAssertEqual(mcp.httpMethod, "POST")
        XCTAssertTrue(mcp.value(forHTTPHeaderField: "Accept")?.contains("text/event-stream") == true, "an MCP client always offers SSE")
        let call = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(mcp.httpBody)) as? [String: Any])
        XCTAssertEqual(call["method"] as? String, "tools/call")
        let params = try XCTUnwrap(call["params"] as? [String: Any])
        XCTAssertEqual(params["name"] as? String, "notify")
        XCTAssertNotNil(params["arguments"] as? [String: String])
    }

    // MARK: Success is only read from an explicit acceptance

    func testOutcomeTrustsOnlyAnExplicitAcceptance() throws {
        let accepted = try JSONSerialization.data(withJSONObject: ["code": 200])
        XCTAssertTrue(PushExampleCommand.outcome(.post, status: 200, data: accepted).success)

        // The Bark surface answers a content-less request with a 200
        // discovery document and delivers nothing.
        let discovery = Data("# Drel Push Discovery".utf8)
        let silent = PushExampleCommand.outcome(.get, status: 200, data: discovery)
        XCTAssertFalse(silent.success)
        XCTAssertTrue(silent.text.contains("200"), silent.text)

        let unknown = try JSONSerialization.data(withJSONObject: ["error": "no paired recipient"])
        let failed = PushExampleCommand.outcome(.json, status: 404, data: unknown)
        XCTAssertFalse(failed.success)
        XCTAssertTrue(failed.text.contains("no paired recipient"), failed.text)
        XCTAssertTrue(failed.text.contains("启用通知"), failed.text)

        XCTAssertFalse(PushExampleCommand.outcome(.post, status: 200, data: nil).success)
    }

    func testMCPOutcomeReadsTheToolResultNotTheHTTPStatus() throws {
        let sent = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1,
            "result": ["content": [["type": "text", "text": "Notification sent successfully"]], "isError": false]
        ])
        XCTAssertTrue(PushExampleCommand.outcome(.mcp, status: 200, data: sent).success)

        let toolError = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1,
            "result": ["content": [["type": "text", "text": "Failed to send notification: no paired recipient (code 404)"]], "isError": true]
        ])
        let toolFailure = PushExampleCommand.outcome(.mcp, status: 200, data: toolError)
        XCTAssertFalse(toolFailure.success)
        XCTAssertTrue(toolFailure.text.contains("no paired recipient"), toolFailure.text)

        let rpcError = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "error": ["code": -32001, "message": "no paired recipient for the device key in this URL"]
        ])
        let handshake = PushExampleCommand.outcome(.mcp, status: 200, data: rpcError)
        XCTAssertFalse(handshake.success)
        XCTAssertTrue(handshake.text.contains("device key in this URL"), handshake.text)

        // A relay that predates the MCP surface answers 404 or 405.
        let old = PushExampleCommand.outcome(.mcp, status: 405, data: nil)
        XCTAssertFalse(old.success)
        XCTAssertTrue(old.text.contains("不支持 MCP"), old.text)
    }

    func testEveryExampleHasATitleAndACommand() {
        XCTAssertEqual(PushExamplePosture.allCases.map(\.title), ["GET", "POST", "JSON", "MCP"])
        for example in PushExamplePosture.allCases {
            XCTAssertFalse(PushExampleCommand.command(example, pushURL: pushURL).isEmpty, "\(example)")
            XCTAssertNotNil(PushExampleCommand.request(example, pushURL: pushURL), "\(example)")
        }
        XCTAssertTrue(PushExampleCommand.command(.mcp, pushURL: "https://api.drel.app").isEmpty, "no key, no MCP command")
    }
}
