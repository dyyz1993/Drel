package main

import (
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"strings"
)

// Drel's MCP surface: a stateless Streamable HTTP server that exposes the
// push relay as one `notify` tool. It is shaped like Bark's MCP server on
// purpose — same tool name, same arguments — so a prompt or a client config
// written for Bark keeps working once the URL is swapped.
//
//	POST /mcp        generic endpoint: the tool needs a device_key argument
//	POST /mcp/:key   device-specific: the URL fixes the recipient
//
// There is no session and no server-initiated stream: the answer to a POST is
// one JSON document, and GET (open a stream) or DELETE (end a session) answer
// 405, which the Streamable HTTP transport allows. Standard library only,
// like the rest of the relay; it mirrors src/mcp.js in the edge Worker.
const (
	mcpNoRecipient  = -32001
	mcpServerName   = "drel"
	mcpInstructions = "Send notifications to the user's Drel app on their phone with the `notify` tool. " +
		"Use it when a long task finishes or when you need a decision from the user; never for progress chatter. " +
		"`group` names the project, so the phone files the notification under it."
	mcpNotifyDescription = "Send a notification to a device via Drel. Use it to tell the user that a long task finished or that a decision is needed."
)

var mcpProtocolVersions = []string{"2025-06-18", "2025-03-26", "2024-11-05"}
var mcpLevels = []string{"active", "passive", "timeSensitive"}

// mcpNotifyArguments is the only set of arguments `notify` accepts. An
// allowlist, not a filter: a sender must not reach internal fields such as
// SourceChannel or Envelope through a tool call.
var mcpNotifyArguments = map[string]bool{
	"title": true, "subtitle": true, "body": true, "markdown": true, "level": true, "volume": true,
	"badge": true, "call": true, "sound": true, "icon": true, "image": true, "group": true,
	"isArchive": true, "ttl": true, "url": true, "copy": true,
}

type mcpError struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
}

type mcpResponse struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id"`
	Result  any             `json:"result,omitempty"`
	Error   *mcpError       `json:"error,omitempty"`
}

var mcpNullID = json.RawMessage("null")

func mcpResult(id json.RawMessage, result any) mcpResponse {
	return mcpResponse{JSONRPC: "2.0", ID: id, Result: result}
}

func mcpRPCError(id json.RawMessage, code int, message string) mcpResponse {
	return mcpResponse{JSONRPC: "2.0", ID: id, Error: &mcpError{Code: code, Message: message}}
}

// A failed tool call is a result with isError, not a JSON-RPC error.
func mcpToolFailure(id json.RawMessage, text string) mcpResponse {
	return mcpResult(id, map[string]any{
		"content": []any{map[string]string{"type": "text", "text": text}},
		"isError": true,
	})
}

// mcpNotifyInputSchema is the `notify` tool's input schema, in Bark's
// argument names.
func mcpNotifyInputSchema(requireKey bool) map[string]any {
	str := func(description string) map[string]any {
		return map[string]any{"type": "string", "description": description}
	}
	properties := map[string]any{
		"title":     str("Notification title"),
		"subtitle":  str("Notification subtitle"),
		"body":      str("Notification content"),
		"markdown":  str("Markdown notification content. Overrides body."),
		"level":     map[string]any{"type": "string", "enum": mcpLevels, "description": "Interruption level"},
		"volume":    map[string]any{"type": "number", "minimum": 0, "maximum": 10, "description": "Alert volume for time-sensitive notifications"},
		"badge":     map[string]any{"type": "integer", "description": "Badge number"},
		"call":      str(`Set to "1" to repeat the notification ringtone like a call`),
		"sound":     str("Notification sound"),
		"icon":      str("Notification icon URL"),
		"image":     str("Notification image URL"),
		"group":     str("Notification group"),
		"isArchive": str(`Set to "1" to save the notification in Inbox`),
		"ttl":       map[string]any{"type": "number", "description": "Time to live in seconds"},
		"url":       str("URL to open when the notification is tapped"),
		"copy":      str("Text to copy on the copy action"),
	}
	required := []string{}
	if requireKey {
		properties["device_key"] = str("The recipient's Drel device key")
		required = append(required, "device_key")
	}
	return map[string]any{"type": "object", "properties": properties, "required": required}
}

// deliverDirect sends one plain push to a registered recipient and reports
// the status and reason the JSON surface answers with, so a caller speaking
// another protocol can relay the same verdict.
func (s *server) deliverDirect(input pushRequest) (int, string) {
	if s.apns == nil {
		return 503, "APNs is not configured"
	}
	recipient, ok := s.store.recipient(input.DeviceKey)
	if !ok {
		return 404, "no paired recipient"
	}
	if !input.hasDirectContentOrAction() {
		return 400, "a direct push needs a title, body, or supported action"
	}
	if err := s.apns.sendPlain(recipient.DeviceToken, input, input.messageID(), s.sourceChannelFor(recipient)); err != nil {
		log.Printf("APNs direct delivery failed for registered recipient: %v", err)
		return 502, "APNs delivery failed"
	}
	return 200, ""
}

func (s *server) serveMCP(w http.ResponseWriter, r *http.Request) {
	// /mcp alone is the generic endpoint; /mcp/<key> the device-specific one.
	// Anything else under /mcp is not an MCP path.
	pathKey := ""
	if r.URL.Path != "/mcp" {
		pathKey = strings.TrimPrefix(r.URL.Path, "/mcp/")
		if pathKey == "" || strings.Contains(pathKey, "/") {
			writeError(w, 404, "not found")
			return
		}
	}

	switch r.Method {
	case http.MethodOptions:
		w.WriteHeader(http.StatusNoContent)
		return
	case http.MethodPost:
		// No session and no server-initiated stream: the transport allows 405.
	default:
		w.Header().Set("allow", "POST")
		w.WriteHeader(http.StatusMethodNotAllowed)
		return
	}
	contentType := strings.ToLower(r.Header.Get("Content-Type"))
	if !strings.Contains(contentType, "json") && !strings.Contains(contentType, "text/plain") {
		writeMCP(w, r, http.StatusUnsupportedMediaType, mcpRPCError(mcpNullID, -32600, "Content-Type must be application/json"))
		return
	}
	var raw json.RawMessage
	if decodeJSON(w, r, &raw) != nil {
		writeMCP(w, r, http.StatusOK, mcpRPCError(mcpNullID, -32700, "Parse error"))
		return
	}

	paired := false
	if pathKey != "" {
		_, paired = s.store.recipient(pathKey)
	}

	if strings.HasPrefix(strings.TrimLeft(string(raw), " \t\r\n"), "[") {
		var batch []json.RawMessage
		if err := json.Unmarshal(raw, &batch); err != nil {
			writeMCP(w, r, http.StatusOK, mcpRPCError(mcpNullID, -32700, "Parse error"))
			return
		}
		if len(batch) == 0 {
			writeMCP(w, r, http.StatusOK, mcpRPCError(mcpNullID, -32600, "Invalid Request: empty batch"))
			return
		}
		replies := make([]mcpResponse, 0, len(batch))
		for _, item := range batch {
			if reply, answered := s.answerMCP(pathKey, paired, item); answered {
				replies = append(replies, reply)
			}
		}
		if len(replies) == 0 {
			w.WriteHeader(http.StatusAccepted)
			return
		}
		writeMCP(w, r, http.StatusOK, replies)
		return
	}
	if reply, answered := s.answerMCP(pathKey, paired, raw); answered {
		writeMCP(w, r, http.StatusOK, reply)
		return
	}
	w.WriteHeader(http.StatusAccepted)
}

// answerMCP answers one JSON-RPC message. answered is false for a
// notification, which never gets a reply.
func (s *server) answerMCP(pathKey string, paired bool, raw json.RawMessage) (reply mcpResponse, answered bool) {
	var message struct {
		ID     json.RawMessage `json:"id"`
		Method any             `json:"method"`
		Params struct {
			ProtocolVersion string `json:"protocolVersion"`
			Name            string `json:"name"`
			Arguments       any    `json:"arguments"`
		} `json:"params"`
	}
	if err := json.Unmarshal(raw, &message); err != nil {
		return mcpRPCError(mcpNullID, -32600, "Invalid Request"), true
	}
	id := message.ID
	// A notification (no id) is never answered, well-formed or not.
	if len(id) == 0 {
		return mcpResponse{}, false
	}
	if id[0] != '"' && id[0] != 'n' && (id[0] < '0' || id[0] > '9') && id[0] != '-' {
		return mcpRPCError(mcpNullID, -32600, "Invalid Request: id must be a string, a number or null"), true
	}
	method, _ := message.Method.(string)
	if method == "" {
		return mcpRPCError(id, -32600, "Invalid Request: method must be a string"), true
	}
	if method == "ping" {
		// struct{}{} survives omitempty where an empty map would not.
		return mcpResult(id, struct{}{}), true
	}
	// Fail the handshake, not the first send: a mistyped or rotated key must
	// read as "could not connect" in the client.
	if pathKey != "" && !paired {
		return mcpRPCError(id, mcpNoRecipient, "no paired recipient for the device key in this URL"), true
	}
	switch method {
	case "initialize":
		version := mcpProtocolVersions[0]
		for _, supported := range mcpProtocolVersions {
			if supported == message.Params.ProtocolVersion {
				version = supported
			}
		}
		return mcpResult(id, map[string]any{
			"protocolVersion": version,
			"capabilities":    map[string]any{"tools": map[string]any{"listChanged": false}},
			"serverInfo":      map[string]any{"name": mcpServerName, "title": "Drel MCP Server", "version": serverVersion},
			"instructions":    mcpInstructions,
		}), true
	case "tools/list":
		return mcpResult(id, map[string]any{"tools": []any{map[string]any{
			"name": "notify", "description": mcpNotifyDescription, "inputSchema": mcpNotifyInputSchema(pathKey == ""),
		}}}), true
	case "tools/call":
		return s.callNotify(pathKey, id, message.Params.Name, message.Params.Arguments), true
	}
	return mcpRPCError(id, -32601, "Method not found: "+method), true
}

func (s *server) callNotify(pathKey string, id json.RawMessage, name string, arguments any) mcpResponse {
	if name != "notify" {
		return mcpRPCError(id, -32602, "Unknown tool: "+name)
	}
	args, _ := arguments.(map[string]any)
	if arguments != nil && args == nil {
		return mcpRPCError(id, -32602, "Invalid arguments: expected an object")
	}
	// The URL fixes the recipient, exactly like Bark; a device_key argument is
	// only the generic endpoint's way of naming one.
	deviceKey := pathKey
	if deviceKey == "" {
		if key, ok := args["device_key"].(string); ok && strings.TrimSpace(key) != "" {
			deviceKey = strings.TrimSpace(key)
		} else if key, ok := args["deviceKey"].(string); ok {
			deviceKey = strings.TrimSpace(key)
		}
	}
	if deviceKey == "" {
		return mcpToolFailure(id, "device_key is required")
	}

	fields := map[string]any{"deviceKey": deviceKey}
	for field, value := range args {
		if !mcpNotifyArguments[field] || value == nil {
			continue
		}
		if text, ok := value.(string); ok && text == "" {
			continue
		}
		fields[field] = value
	}
	coerceBarkJSONFields(fields)
	encoded, err := json.Marshal(fields)
	if err != nil {
		return mcpToolFailure(id, "Invalid arguments: "+err.Error())
	}
	var input pushRequest
	if err := json.Unmarshal(encoded, &input); err != nil {
		return mcpToolFailure(id, "Invalid arguments: "+err.Error())
	}
	input.normalize()
	if input.Level != "" && !containsString(mcpLevels, input.Level) {
		return mcpToolFailure(id, "level must be one of "+strings.Join(mcpLevels, ", "))
	}
	if input.Volume != nil && (*input.Volume < 0 || *input.Volume > 10) {
		return mcpToolFailure(id, "volume must be between 0 and 10")
	}
	// Bark's rule: markdown content replaces the plain body.
	if input.Markdown != "" {
		input.Body = input.Markdown
	}
	if input.Title == "" && input.Body == "" && input.URL == "" {
		return mcpToolFailure(id, "a notification needs a title, a body or markdown")
	}

	status, reason := s.deliverDirect(input)
	if status != 200 {
		return mcpToolFailure(id, fmt.Sprintf("Failed to send notification: %s (code %d)", reason, status))
	}
	return mcpResult(id, map[string]any{
		"content": []any{map[string]string{"type": "text", "text": "Notification sent successfully"}},
		"isError": false,
	})
}

// writeMCP serialises one JSON-RPC message, or a batch of them, the way the
// client asked for: plain JSON, or a single SSE event when the client only
// accepts text/event-stream.
func writeMCP(w http.ResponseWriter, r *http.Request, status int, message any) {
	accept := strings.ToLower(r.Header.Get("Accept"))
	if !strings.Contains(accept, "application/json") && strings.Contains(accept, "text/event-stream") {
		data, err := json.Marshal(message)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "response encoding failed")
			return
		}
		w.Header().Set("content-type", "text/event-stream")
		w.WriteHeader(status)
		_, _ = fmt.Fprintf(w, "event: message\ndata: %s\n\n", data)
		return
	}
	writeJSON(w, status, message)
}

func containsString(list []string, value string) bool {
	for _, item := range list {
		if item == value {
			return true
		}
	}
	return false
}
