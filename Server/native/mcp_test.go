package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"reflect"
	"sort"
	"strings"
	"testing"
)

// One client POST, shaped like an MCP client sends it.
func mcpPostWith(t *testing.T, h http.Handler, path string, message any, accept string) *httptest.ResponseRecorder {
	t.Helper()
	var body string
	if text, ok := message.(string); ok {
		body = text
	} else {
		encoded, err := json.Marshal(message)
		if err != nil {
			t.Fatal(err)
		}
		body = string(encoded)
	}
	req := httptest.NewRequest(http.MethodPost, path, strings.NewReader(body))
	req.Header.Set("content-type", "application/json")
	req.Header.Set("accept", accept)
	response := httptest.NewRecorder()
	h.ServeHTTP(response, req)
	return response
}

func mcpPost(t *testing.T, h http.Handler, path string, message any) *httptest.ResponseRecorder {
	t.Helper()
	return mcpPostWith(t, h, path, message, "application/json, text/event-stream")
}

func decodeMCP(t *testing.T, response *httptest.ResponseRecorder) map[string]any {
	t.Helper()
	var body map[string]any
	if err := json.Unmarshal(response.Body.Bytes(), &body); err != nil {
		t.Fatalf("MCP response is not a JSON object: %v (%s)", err, response.Body.String())
	}
	return body
}

// toolText returns the text and isError flag of a tools/call result.
func toolText(t *testing.T, body map[string]any) (string, bool) {
	t.Helper()
	result, _ := body["result"].(map[string]any)
	content, _ := result["content"].([]any)
	if len(content) != 1 {
		t.Fatalf("unexpected tool result: %#v", body)
	}
	text, _ := content[0].(map[string]any)["text"].(string)
	failed, _ := result["isError"].(bool)
	return text, failed
}

func rpcErrorCode(body map[string]any) float64 {
	err, _ := body["error"].(map[string]any)
	code, _ := err["code"].(float64)
	return code
}

func notifyCall(arguments map[string]any, id int) map[string]any {
	return map[string]any{
		"jsonrpc": "2.0", "id": id, "method": "tools/call",
		"params": map[string]any{"name": "notify", "arguments": arguments},
	}
}

func initializeWith(version string) map[string]any {
	return map[string]any{
		"jsonrpc": "2.0", "id": 0, "method": "initialize",
		"params": map[string]any{
			"protocolVersion": version, "capabilities": map[string]any{},
			"clientInfo": map[string]any{"name": "client", "version": "1"},
		},
	}
}

func deliveredPayloads(captured *capturedAPNS) []map[string]any {
	captured.mu.Lock()
	defer captured.mu.Unlock()
	return append([]map[string]any(nil), captured.requests...)
}

func TestMCPDeviceEndpointCompletesTheHandshakeAndSendsOnePush(t *testing.T) {
	s, captured := newEndToEndServer(t)
	h, deviceKey := pairAndRegister(t, s)
	path := "/mcp/" + deviceKey

	init := decodeMCP(t, mcpPost(t, h, path, initializeWith("2025-06-18")))
	result, _ := init["result"].(map[string]any)
	if init["id"] != float64(0) || result["protocolVersion"] != "2025-06-18" {
		t.Fatalf("initialize answered %#v", init)
	}
	if !reflect.DeepEqual(result["capabilities"], map[string]any{"tools": map[string]any{"listChanged": false}}) {
		t.Fatalf("capabilities wrong: %#v", result["capabilities"])
	}
	if result["serverInfo"].(map[string]any)["name"] != "drel" || !strings.Contains(result["instructions"].(string), "notify") {
		t.Fatalf("serverInfo or instructions wrong: %#v", result)
	}

	ready := mcpPost(t, h, path, map[string]any{"jsonrpc": "2.0", "method": "notifications/initialized"})
	if ready.Code != http.StatusAccepted || ready.Body.Len() != 0 {
		t.Fatalf("initialized notification answered %d: %q", ready.Code, ready.Body.String())
	}

	list := decodeMCP(t, mcpPost(t, h, path, map[string]any{"jsonrpc": "2.0", "id": 1, "method": "tools/list"}))
	tools := list["result"].(map[string]any)["tools"].([]any)
	if len(tools) != 1 || tools[0].(map[string]any)["name"] != "notify" {
		t.Fatalf("tools/list answered %#v", list)
	}
	// Bark's argument names, so a prompt written for Bark carries over, and no
	// device_key on the device endpoint: the URL already names the recipient.
	schema := tools[0].(map[string]any)["inputSchema"].(map[string]any)
	names := []string{}
	for name := range schema["properties"].(map[string]any) {
		names = append(names, name)
	}
	sort.Strings(names)
	want := []string{"badge", "body", "call", "copy", "group", "icon", "image", "isArchive", "level", "markdown", "sound", "subtitle", "title", "ttl", "url", "volume"}
	if !reflect.DeepEqual(names, want) || !reflect.DeepEqual(schema["required"], []any{}) {
		t.Fatalf("notify schema wrong: %#v", schema)
	}

	sent := decodeMCP(t, mcpPost(t, h, path, notifyCall(map[string]any{
		"title": "Build ready", "body": "Open the report", "group": "ci", "call": "1", "ttl": 600, "badge": 1,
	}, 2)))
	if text, failed := toolText(t, sent); failed || text != "Notification sent successfully" {
		t.Fatalf("notify answered %#v", sent)
	}
	payloads := deliveredPayloads(captured)
	if len(payloads) != 1 {
		t.Fatalf("expected one APNs request, got %d", len(payloads))
	}
	aps := payloads[0]["aps"].(map[string]any)
	alert := aps["alert"].(map[string]any)
	if alert["title"] != "Build ready" || alert["body"] != "Open the report" || aps["thread-id"] != "ci" {
		t.Fatalf("payload wrong: %#v", payloads[0])
	}
	// Bark spells booleans as "1"; the app decodes strict JSON types.
	if payloads[0]["call"] != true || payloads[0]["ttl"] != float64(600) || payloads[0]["badge"] != float64(1) {
		t.Fatalf("payload lost its field types: %#v", payloads[0])
	}
	// The relay-owned channel tag; a sender cannot choose it.
	if payloads[0]["drelSourceChannel"] != "drel.selfhosted.https://push.example.test" {
		t.Fatalf("payload channel wrong: %#v", payloads[0])
	}

	pong := decodeMCP(t, mcpPost(t, h, path, map[string]any{"jsonrpc": "2.0", "id": 3, "method": "ping"}))
	if !reflect.DeepEqual(pong["result"], map[string]any{}) {
		t.Fatalf("ping answered %#v", pong)
	}
}

func TestMCPGenericEndpointTakesTheRecipientFromDeviceKey(t *testing.T) {
	s, captured := newEndToEndServer(t)
	h, deviceKey := pairAndRegister(t, s)

	list := decodeMCP(t, mcpPost(t, h, "/mcp", map[string]any{"jsonrpc": "2.0", "id": 1, "method": "tools/list"}))
	schema := list["result"].(map[string]any)["tools"].([]any)[0].(map[string]any)["inputSchema"].(map[string]any)
	if !reflect.DeepEqual(schema["required"], []any{"device_key"}) {
		t.Fatalf("generic notify schema wrong: %#v", schema)
	}

	missing := decodeMCP(t, mcpPost(t, h, "/mcp", notifyCall(map[string]any{"title": "t", "body": "b"}, 2)))
	if text, failed := toolText(t, missing); !failed || !strings.Contains(text, "device_key is required") {
		t.Fatalf("missing device_key answered %#v", missing)
	}

	sent := decodeMCP(t, mcpPost(t, h, "/mcp", notifyCall(map[string]any{"device_key": deviceKey, "body": "generic endpoint"}, 3)))
	if text, failed := toolText(t, sent); failed || text != "Notification sent successfully" {
		t.Fatalf("generic notify answered %#v", sent)
	}
	payloads := deliveredPayloads(captured)
	if len(payloads) != 1 {
		t.Fatalf("expected one APNs request, got %d", len(payloads))
	}

	unknown := decodeMCP(t, mcpPost(t, h, "/mcp", notifyCall(map[string]any{"device_key": "nobody", "body": "b"}, 9)))
	if text, failed := toolText(t, unknown); !failed || text != "Failed to send notification: no paired recipient (code 404)" {
		t.Fatalf("unknown device_key answered %#v", unknown)
	}
	if len(deliveredPayloads(captured)) != 1 {
		t.Fatal("an unknown device_key delivered a push")
	}
}

func TestMCPURLKeyWinsOverDeviceKeyArgument(t *testing.T) {
	s, captured := newEndToEndServer(t)
	h, deviceKey := pairAndRegister(t, s)
	sent := decodeMCP(t, mcpPost(t, h, "/mcp/"+deviceKey, notifyCall(map[string]any{"device_key": "nobody", "body": "url wins"}, 1)))
	if text, failed := toolText(t, sent); failed || text != "Notification sent successfully" {
		t.Fatalf("notify answered %#v", sent)
	}
	payloads := deliveredPayloads(captured)
	if len(payloads) != 1 || payloads[0]["aps"].(map[string]any)["alert"].(map[string]any)["body"] != "url wins" {
		t.Fatalf("payload wrong: %#v", payloads)
	}
}

func TestMCPMarkdownReplacesBodyAndInternalFieldsNeverPassThrough(t *testing.T) {
	s, captured := newEndToEndServer(t)
	h, deviceKey := pairAndRegister(t, s)
	sent := decodeMCP(t, mcpPost(t, h, "/mcp/"+deviceKey, notifyCall(map[string]any{
		"body":     "plain text",
		"markdown": "## Deployed\n\n- [x] build 42",
		"level":    "timeSensitive",
		// None of these are `notify` arguments; a tool call must not reach them.
		"drelSourceChannel": "drel.selfhosted.https://evil.example",
		"appId":             "com.evil",
		"route":             "/x",
		"drelEnvelope":      "bm9wZQ",
	}, 1)))
	if text, failed := toolText(t, sent); failed || text != "Notification sent successfully" {
		t.Fatalf("notify answered %#v", sent)
	}
	payloads := deliveredPayloads(captured)
	if len(payloads) != 1 {
		t.Fatalf("expected one APNs request, got %d", len(payloads))
	}
	payload := payloads[0]
	aps := payload["aps"].(map[string]any)
	if alert := aps["alert"].(map[string]any); alert["body"] != "## Deployed\n\n- [x] build 42" {
		t.Fatalf("markdown did not replace the body: %#v", payload)
	}
	if aps["interruption-level"] != "time-sensitive" || payload["markdown"] != "## Deployed\n\n- [x] build 42" {
		t.Fatalf("payload wrong: %#v", payload)
	}
	if payload["drelSourceChannel"] != "drel.selfhosted.https://push.example.test" {
		t.Fatalf("a tool call chose the source channel: %#v", payload)
	}
	for _, field := range []string{"appId", "route", "approval", "drelEnvelope"} {
		if _, present := payload[field]; present {
			t.Fatalf("%s passed through a tool call: %#v", field, payload)
		}
	}
}

func TestMCPCallWithNothingToSayOrABadLevelIsAToolError(t *testing.T) {
	s, captured := newEndToEndServer(t)
	h, deviceKey := pairAndRegister(t, s)

	empty := decodeMCP(t, mcpPost(t, h, "/mcp/"+deviceKey, notifyCall(map[string]any{"group": "ci"}, 1)))
	if text, failed := toolText(t, empty); !failed || !strings.Contains(text, "needs a title, a body or markdown") {
		t.Fatalf("empty notify answered %#v", empty)
	}
	level := decodeMCP(t, mcpPost(t, h, "/mcp/"+deviceKey, notifyCall(map[string]any{"body": "b", "level": "critical"}, 2)))
	if text, failed := toolText(t, level); !failed || !strings.Contains(text, "level must be one of") {
		t.Fatalf("bad level answered %#v", level)
	}
	if len(deliveredPayloads(captured)) != 0 {
		t.Fatal("a rejected call delivered a push")
	}
}

func TestMCPUnknownKeyFailsTheHandshakeInsteadOfTheFirstSend(t *testing.T) {
	s, captured := newEndToEndServer(t)
	h, _ := pairAndRegister(t, s)
	requests := []map[string]any{
		initializeWith("2025-06-18"),
		{"jsonrpc": "2.0", "id": 1, "method": "tools/list"},
		notifyCall(map[string]any{"body": "b"}, 2),
	}
	for _, message := range requests {
		body := decodeMCP(t, mcpPost(t, h, "/mcp/typo-key", message))
		detail, _ := body["error"].(map[string]any)
		if rpcErrorCode(body) != mcpNoRecipient || !strings.Contains(detail["message"].(string), "no paired recipient") {
			t.Fatalf("unknown key answered %#v", body)
		}
	}
	// A notification is never answered, even for an unknown key.
	ready := mcpPost(t, h, "/mcp/typo-key", map[string]any{"jsonrpc": "2.0", "method": "notifications/initialized"})
	if ready.Code != http.StatusAccepted {
		t.Fatalf("initialized notification answered %d", ready.Code)
	}
	if len(deliveredPayloads(captured)) != 0 {
		t.Fatal("an unknown key delivered a push")
	}
}

func TestMCPProtocolErrorsAndRefusedVerbs(t *testing.T) {
	s, captured := newEndToEndServer(t)
	h, deviceKey := pairAndRegister(t, s)
	path := "/mcp/" + deviceKey

	parse := decodeMCP(t, mcpPost(t, h, path, "{not-json"))
	if rpcErrorCode(parse) != -32700 {
		t.Fatalf("malformed JSON answered %#v", parse)
	}
	method := decodeMCP(t, mcpPost(t, h, path, map[string]any{"jsonrpc": "2.0", "id": 1, "method": "resources/list"}))
	if rpcErrorCode(method) != -32601 {
		t.Fatalf("unknown method answered %#v", method)
	}
	tool := decodeMCP(t, mcpPost(t, h, path, map[string]any{"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": map[string]any{"name": "email"}}))
	if rpcErrorCode(tool) != -32602 {
		t.Fatalf("unknown tool answered %#v", tool)
	}
	args := decodeMCP(t, mcpPost(t, h, path, map[string]any{"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": map[string]any{"name": "notify", "arguments": "body=x"}}))
	if rpcErrorCode(args) != -32602 {
		t.Fatalf("non-object arguments answered %#v", args)
	}

	// text/plain is what browser and CLI clients send when they cannot set JSON.
	plain := httptest.NewRequest(http.MethodPost, path, strings.NewReader(`{"jsonrpc":"2.0","id":1,"method":"ping"}`))
	plain.Header.Set("content-type", "text/plain")
	plainResponse := httptest.NewRecorder()
	h.ServeHTTP(plainResponse, plain)
	if plainResponse.Code != http.StatusOK {
		t.Fatalf("text/plain answered %d: %s", plainResponse.Code, plainResponse.Body.String())
	}

	form := httptest.NewRequest(http.MethodPost, path, strings.NewReader("title=x"))
	form.Header.Set("content-type", "application/x-www-form-urlencoded")
	formResponse := httptest.NewRecorder()
	h.ServeHTTP(formResponse, form)
	if formResponse.Code != http.StatusUnsupportedMediaType {
		t.Fatalf("form content type answered %d", formResponse.Code)
	}

	// No session and no server-initiated stream: the transport allows 405.
	for _, verb := range []string{http.MethodGet, http.MethodDelete} {
		request := httptest.NewRequest(verb, path, nil)
		response := httptest.NewRecorder()
		h.ServeHTTP(response, request)
		if response.Code != http.StatusMethodNotAllowed || response.Header().Get("allow") != "POST" {
			t.Fatalf("%s answered %d allow=%q", verb, response.Code, response.Header().Get("allow"))
		}
	}
	options := httptest.NewRequest(http.MethodOptions, "/mcp", nil)
	optionsResponse := httptest.NewRecorder()
	h.ServeHTTP(optionsResponse, options)
	if optionsResponse.Code != http.StatusNoContent {
		t.Fatalf("OPTIONS answered %d", optionsResponse.Code)
	}
	if len(deliveredPayloads(captured)) != 0 {
		t.Fatal("a rejected request delivered a push")
	}
}

func TestMCPBatchesAnswerInOrderAndNotificationOnlyBatchesAreAccepted(t *testing.T) {
	s, _ := newEndToEndServer(t)
	h, deviceKey := pairAndRegister(t, s)
	path := "/mcp/" + deviceKey

	batch := mcpPost(t, h, path, []map[string]any{
		{"jsonrpc": "2.0", "method": "notifications/initialized"},
		{"jsonrpc": "2.0", "id": "a", "method": "ping"},
		{"jsonrpc": "2.0", "id": "b", "method": "tools/list"},
	})
	var replies []map[string]any
	if err := json.Unmarshal(batch.Body.Bytes(), &replies); err != nil {
		t.Fatalf("batch answered %d: %s", batch.Code, batch.Body.String())
	}
	if len(replies) != 2 || replies[0]["id"] != "a" || replies[1]["id"] != "b" {
		t.Fatalf("batch answered %s", batch.Body.String())
	}

	quiet := mcpPost(t, h, path, []map[string]any{{"jsonrpc": "2.0", "method": "notifications/cancelled"}})
	if quiet.Code != http.StatusAccepted {
		t.Fatalf("notification-only batch answered %d: %s", quiet.Code, quiet.Body.String())
	}

	empty := decodeMCP(t, mcpPost(t, h, path, []map[string]any{}))
	if rpcErrorCode(empty) != -32600 {
		t.Fatalf("empty batch answered %#v", empty)
	}
}

func TestMCPProtocolVersionFallsBackAndAnSSEOnlyClientGetsSSE(t *testing.T) {
	s, _ := newEndToEndServer(t)
	h, deviceKey := pairAndRegister(t, s)
	path := "/mcp/" + deviceKey

	old := decodeMCP(t, mcpPost(t, h, path, initializeWith("2024-11-05")))
	if old["result"].(map[string]any)["protocolVersion"] != "2024-11-05" {
		t.Fatalf("an older protocol version was not honoured: %#v", old)
	}
	future := decodeMCP(t, mcpPost(t, h, path, initializeWith("2099-01-01")))
	if future["result"].(map[string]any)["protocolVersion"] != "2025-06-18" {
		t.Fatalf("an unknown protocol version was not negotiated down: %#v", future)
	}

	sse := mcpPostWith(t, h, path, map[string]any{"jsonrpc": "2.0", "id": 1, "method": "ping"}, "text/event-stream")
	if !strings.HasPrefix(sse.Header().Get("content-type"), "text/event-stream") {
		t.Fatalf("SSE-only client got %q", sse.Header().Get("content-type"))
	}
	if sse.Body.String() != "event: message\ndata: {\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{}}\n\n" {
		t.Fatalf("SSE frame wrong: %q", sse.Body.String())
	}
}

func TestMCPIssuesNoSessionAndLeavesOtherPathsAlone(t *testing.T) {
	s, captured := newEndToEndServer(t)
	h, deviceKey := pairAndRegister(t, s)
	path := "/mcp/" + deviceKey

	init := mcpPost(t, h, path, initializeWith("2025-06-18"))
	if init.Header().Get("mcp-session-id") != "" {
		t.Fatalf("a session id was issued: %q", init.Header().Get("mcp-session-id"))
	}

	// Deeper paths are neither MCP nor a Bark push keyed "mcp".
	for _, stray := range []string{"/mcp/" + deviceKey + "/extra", "/mcp/"} {
		response := httptest.NewRecorder()
		h.ServeHTTP(response, httptest.NewRequest(http.MethodGet, stray, nil))
		if response.Code != http.StatusNotFound {
			t.Fatalf("%s answered %d", stray, response.Code)
		}
	}

	// The Bark surface keeps working next to it.
	bark := httptest.NewRecorder()
	h.ServeHTTP(bark, httptest.NewRequest(http.MethodGet, "/"+deviceKey+"/Title/Body", nil))
	if bark.Code != http.StatusOK || len(deliveredPayloads(captured)) != 1 {
		t.Fatalf("Bark path answered %d with %d deliveries", bark.Code, len(deliveredPayloads(captured)))
	}
}

func TestMCPNotifyInputSchemaRequiresDeviceKeyOnlyOnTheGenericEndpoint(t *testing.T) {
	generic := mcpNotifyInputSchema(true)
	specific := mcpNotifyInputSchema(false)
	if !reflect.DeepEqual(generic["required"], []string{"device_key"}) || !reflect.DeepEqual(specific["required"], []string{}) {
		t.Fatalf("required arguments wrong: %v / %v", generic["required"], specific["required"])
	}
	if _, present := specific["properties"].(map[string]any)["device_key"]; present {
		t.Fatal("the device endpoint must not ask for device_key")
	}
	if generic["properties"].(map[string]any)["device_key"].(map[string]any)["type"] != "string" {
		t.Fatal("device_key must be a string")
	}
	if !reflect.DeepEqual(specific["properties"].(map[string]any)["level"].(map[string]any)["enum"], []string{"active", "passive", "timeSensitive"}) {
		t.Fatal("level enum must list what Drel honours")
	}
}

// Opt-in interop test. Set DREL_MCP_SDK_DIR to an unpacked
// @modelcontextprotocol/sdk (package root) and this drives the reference MCP
// client through a real HTTP session against the relay. The other tests speak
// JSON-RPC by hand; this proves the reference client agrees with the wire
// format.
func TestMCPInteropWithReferenceClient(t *testing.T) {
	sdkDir := os.Getenv("DREL_MCP_SDK_DIR")
	if sdkDir == "" {
		t.Skip("set DREL_MCP_SDK_DIR to an unpacked @modelcontextprotocol/sdk")
	}
	s, captured := newEndToEndServer(t)
	h, deviceKey := pairAndRegister(t, s)
	server := httptest.NewServer(h)
	defer server.Close()

	run := func(endpoint string, extra ...string) string {
		t.Helper()
		args := append([]string{"../../tools/verify-mcp-interop.mjs", server.URL + endpoint, "--sdk", sdkDir}, extra...)
		output, err := exec.Command("node", args...).CombinedOutput()
		if err != nil {
			t.Fatalf("interop client failed: %v\n%s", err, output)
		}
		return string(output)
	}

	// The device endpoint delivers one real push through the reference client.
	if output := run("/mcp/"+deviceKey, "--send"); !strings.Contains(output, "6 passed, 0 failed") {
		t.Fatalf("device endpoint interop output: %s", output)
	}
	if len(deliveredPayloads(captured)) != 1 {
		t.Fatalf("expected one APNs request through the reference client, got %d", len(deliveredPayloads(captured)))
	}
	// The generic endpoint is listed without a device_key to send with.
	if output := run("/mcp"); !strings.Contains(output, "5 passed, 0 failed") {
		t.Fatalf("generic endpoint interop output: %s", output)
	}
	if len(deliveredPayloads(captured)) != 1 {
		t.Fatal("listing tools delivered a push")
	}
}
