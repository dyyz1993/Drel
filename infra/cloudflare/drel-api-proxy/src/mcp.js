/**
 * Drel's MCP surface: a stateless Streamable HTTP server that exposes the
 * official push as one `notify` tool. It is shaped like Bark's MCP server on
 * purpose — same tool name, same arguments — so a prompt or a client config
 * written for Bark keeps working once the URL is swapped.
 *
 *   POST /mcp            generic endpoint: the tool needs a device_key argument
 *   POST /mcp/:key       device-specific: the URL fixes the recipient
 *
 * There is no session and no server-initiated stream: the answer to a POST is
 * one JSON document, and GET (open a stream) or DELETE (end a session) answer
 * 405, which the Streamable HTTP transport allows.
 */

import {
  coercePushField,
  deliverPushRequest,
  lookupDevice,
  queryPushRequest,
} from "./official-push.js";

const PROTOCOL_VERSIONS = ["2025-06-18", "2025-03-26", "2024-11-05"];
const LEVELS = ["active", "passive", "timeSensitive"];

// The only arguments `notify` accepts. An allowlist, not a filter: a sender
// must not reach internal fields such as drelSourceChannel or drelEnvelope
// through a tool call.
const NOTIFY_ARGUMENTS = [
  "title", "subtitle", "body", "markdown", "level", "volume", "badge", "call",
  "sound", "icon", "image", "group", "isArchive", "ttl", "url", "copy",
];

const INSTRUCTIONS = [
  "Send notifications to the user's Drel app on their phone with the `notify` tool.",
  "Use it when a long task finishes or when you need a decision from the user; never for progress chatter.",
  "`group` names the project, so the phone files the notification under it.",
].join(" ");

const BASE_HEADERS = {
  "cache-control": "no-store",
  "x-content-type-options": "nosniff",
};

/** The `notify` tool's input schema, in Bark's argument names. */
export function notifyToolInputSchema(requireKey) {
  const string = (description) => ({ type: "string", description });
  return {
    type: "object",
    properties: {
      ...(requireKey ? { device_key: string("The recipient's Drel device key") } : {}),
      title: string("Notification title"),
      subtitle: string("Notification subtitle"),
      body: string("Notification content"),
      markdown: string("Markdown notification content. Overrides body."),
      level: { type: "string", enum: LEVELS, description: "Interruption level" },
      volume: { type: "number", minimum: 0, maximum: 10, description: "Alert volume for time-sensitive notifications" },
      badge: { type: "integer", description: "Badge number" },
      call: string('Set to "1" to repeat the notification ringtone like a call'),
      sound: string("Notification sound"),
      icon: string("Notification icon URL"),
      image: string("Notification image URL"),
      group: string("Notification group"),
      isArchive: string('Set to "1" to save the notification in Inbox'),
      ttl: { type: "number", description: "Time to live in seconds" },
      url: string("URL to open when the notification is tapped"),
      copy: string("Text to copy on the copy action"),
    },
    required: requireKey ? ["device_key"] : [],
  };
}

export const NOTIFY_TOOL_DESCRIPTION =
  "Send a notification to a device via Drel. Use it to tell the user that a long task finished or that a decision is needed.";

function rpcResult(id, result) {
  return { jsonrpc: "2.0", id, result };
}

function rpcError(id, code, message) {
  return { jsonrpc: "2.0", id, error: { code, message } };
}

const NO_RECIPIENT = -32001;

function toolFailure(id, text) {
  return rpcResult(id, { content: [{ type: "text", text }], isError: true });
}

/**
 * Serialises one JSON-RPC message, or a batch of them, the way the client
 * asked for: plain JSON, or a single SSE event when the client only accepts
 * text/event-stream.
 */
function respond(request, message, status = 200) {
  const headers = new Headers(BASE_HEADERS);
  const accept = (request.headers.get("accept") || "").toLowerCase();
  const sseOnly = !accept.includes("application/json") && accept.includes("text/event-stream");
  if (sseOnly) {
    headers.set("content-type", "text/event-stream");
    return new Response(`event: message\ndata: ${JSON.stringify(message)}\n\n`, { status, headers });
  }
  headers.set("content-type", "application/json");
  return new Response(JSON.stringify(message), { status, headers });
}

function accepted() {
  // A notification gets no JSON-RPC answer; the transport still wants a 2xx.
  return new Response(null, { status: 202, headers: BASE_HEADERS });
}

/** One JSON-RPC message in, one JSON-RPC message out (null for a notification). */
async function answer(env, origin, pathKey, paired, message) {
  if (!message || typeof message !== "object" || Array.isArray(message)) {
    return rpcError(null, -32600, "Invalid Request");
  }
  const { id, method, params } = message;
  if (id !== undefined && id !== null && typeof id !== "string" && typeof id !== "number") {
    return rpcError(null, -32600, "Invalid Request: id must be a string, a number or null");
  }
  const replyID = id ?? null;
  // A notification (no id) is never answered, well-formed or not.
  if (id === undefined) return null;
  if (typeof method !== "string") return rpcError(replyID, -32600, "Invalid Request: method must be a string");
  if (method === "ping") return rpcResult(replyID, {});
  // Fail the handshake, not the first send: a mistyped or rotated key must
  // read as "could not connect" in the client.
  if (pathKey && !paired) {
    return rpcError(replyID, NO_RECIPIENT, "no paired recipient for the device key in this URL");
  }
  if (method === "initialize") {
    const requested = params?.protocolVersion;
    return rpcResult(replyID, {
      protocolVersion: PROTOCOL_VERSIONS.includes(requested) ? requested : PROTOCOL_VERSIONS[0],
      capabilities: { tools: { listChanged: false } },
      serverInfo: { name: "drel", title: "Drel MCP Server", version: env.DREL_EDGE_VERSION || "edge" },
      instructions: INSTRUCTIONS,
    });
  }
  if (method === "tools/list") {
    return rpcResult(replyID, {
      tools: [{
        name: "notify",
        description: NOTIFY_TOOL_DESCRIPTION,
        inputSchema: notifyToolInputSchema(!pathKey),
      }],
    });
  }
  if (method === "tools/call") return callNotify(env, origin, pathKey, replyID, params);
  return rpcError(replyID, -32601, `Method not found: ${method}`);
}

async function callNotify(env, origin, pathKey, id, params) {
  if (params?.name !== "notify") return rpcError(id, -32602, `Unknown tool: ${String(params?.name)}`);
  const args = params.arguments;
  if (args !== undefined && args !== null && (typeof args !== "object" || Array.isArray(args))) {
    return rpcError(id, -32602, "Invalid arguments: expected an object");
  }
  // The URL fixes the recipient, exactly like Bark; a device_key argument is
  // only the generic endpoint's way of naming one.
  const argKey = args?.device_key ?? args?.deviceKey;
  const deviceKey = pathKey || (typeof argKey === "string" ? argKey.trim() : "");
  if (!deviceKey) return toolFailure(id, "device_key is required");

  const input = queryPushRequest(deviceKey, new URLSearchParams());
  for (const name of NOTIFY_ARGUMENTS) {
    if (args?.[name] === undefined) continue;
    const value = coercePushField(name, args[name]);
    if (value === undefined || value === null || value === "") continue;
    input[name] = value;
  }
  if (input.level && !LEVELS.includes(input.level)) {
    return toolFailure(id, `level must be one of ${LEVELS.join(", ")}`);
  }
  if (input.volume !== undefined && (input.volume < 0 || input.volume > 10)) {
    return toolFailure(id, "volume must be between 0 and 10");
  }
  // Bark's rule: markdown content replaces the plain body.
  if (input.markdown) input.body = input.markdown;
  if (!input.title && !input.body && !input.url) {
    return toolFailure(id, "a notification needs a title, a body or markdown");
  }

  const response = await deliverPushRequest(env, input, origin);
  if (response.status !== 200) {
    const detail = await response.json().catch(() => ({}));
    const reason = detail.error || response.statusText;
    return toolFailure(id, `Failed to send notification: ${reason} (code ${response.status})`);
  }
  return rpcResult(id, {
    content: [{ type: "text", text: "Notification sent successfully" }],
    isError: false,
  });
}

/**
 * Answers an MCP request, or returns null when the request is not for the
 * MCP surface so the caller can keep routing.
 */
export async function handleMCP(request, env) {
  const url = new URL(request.url);
  const specific = url.pathname.match(/^\/mcp\/([^/]+)$/);
  if (url.pathname !== "/mcp" && !specific) return null;

  if (request.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: BASE_HEADERS });
  }
  if (request.method !== "POST") {
    // Streamable HTTP lets a server without sessions or server-initiated
    // streams refuse both of these.
    return new Response(null, { status: 405, headers: { ...BASE_HEADERS, allow: "POST" } });
  }
  const contentType = (request.headers.get("content-type") || "").toLowerCase();
  if (!contentType.includes("json") && !contentType.includes("text/plain")) {
    return respond(request, rpcError(null, -32600, "Content-Type must be application/json"), 415);
  }

  let message;
  try {
    message = JSON.parse(await request.text());
  } catch {
    return respond(request, rpcError(null, -32700, "Parse error"));
  }

  let pathKey = "";
  let paired = false;
  if (specific) {
    try {
      pathKey = decodeURIComponent(specific[1]);
    } catch {
      pathKey = specific[1];
    }
    paired = Boolean(await lookupDevice(env, pathKey));
  }

  try {
    if (Array.isArray(message)) {
      if (!message.length) return respond(request, rpcError(null, -32600, "Invalid Request: empty batch"));
      const replies = [];
      for (const item of message) {
        const reply = await answer(env, url.origin, pathKey, paired, item);
        if (reply) replies.push(reply);
      }
      return replies.length ? respond(request, replies) : accepted();
    }
    const reply = await answer(env, url.origin, pathKey, paired, message);
    return reply ? respond(request, reply) : accepted();
  } catch (error) {
    return respond(request, rpcError(null, -32603, String(error.message || error)));
  }
}
