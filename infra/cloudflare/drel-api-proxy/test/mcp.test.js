import test from "node:test";
import assert from "node:assert/strict";

import { OfficialPushRegistry } from "../src/official-push.js";
import { handleMCP, notifyToolInputSchema } from "../src/mcp.js";

function testEnv(overrides = {}) {
  return {
    DREL_PUSH_AT_EDGE: "1",
    APNS_KEY_ID: "KEY123",
    APNS_TEAM_ID: "TEAM",
    APNS_AUTH_KEY_P8: [
      "-----BEGIN PRIVATE KEY-----",
      "MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQ==",
      "-----END PRIVATE KEY-----",
    ].join("\n"),
    APNS_TOPIC: "com.webbridgekit.superapp",
    GATEWAY_PUBLIC_BASE_URL: "https://hub.example.test",
    ...overrides,
  };
}

function mockStorage() {
  const map = new Map();
  return {
    map,
    state: {
      storage: {
        get: async (k) => map.get(k),
        put: async (k, v) => map.set(k, v),
        delete: async (k) => map.delete(k),
        has: async (k) => map.has(k),
      },
    },
  };
}

/** An edge env whose registry knows `deviceKey`, with a real signing key. */
async function pairedEnv(deviceKey = "realkey1") {
  const { state } = mockStorage();
  const registry = new OfficialPushRegistry(state, testEnv());
  await registry.fetch(
    new Request("https://registry/device", {
      method: "PUT",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ deviceKey, deviceToken: "tok", platform: "iOS" }),
    })
  );
  const inner = registry.fetch.bind(registry);
  registry.fetch = async (input, init) => {
    const request = input instanceof Request ? input : new Request(input, init);
    const url = new URL(request.url);
    const body = request.body ? await request.text() : undefined;
    return inner(new Request(`https://registry${url.pathname}${url.search}`, {
      method: request.method,
      headers: request.headers,
      body,
    }));
  };
  const namespace = { idFromName: () => "test-id", get: () => registry };
  const { generateKeyPairSync } = await import("node:crypto");
  const { privateKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
  return testEnv({
    OFFICIAL_PUSH_REGISTRY: namespace,
    APNS_AUTH_KEY_P8: privateKey.export({ format: "pem", type: "pkcs8" }),
  });
}

function captureDeliveries(t) {
  const deliveries = [];
  const realFetch = globalThis.fetch;
  globalThis.fetch = async (url, init) => {
    deliveries.push({ url: String(url), body: init?.body ? JSON.parse(init.body) : null });
    return { ok: true, status: 200, text: async () => "" };
  };
  t.after(() => {
    globalThis.fetch = realFetch;
  });
  return deliveries;
}

/** One client POST, shaped like the MCP TypeScript SDK sends it. */
function post(path, message, init = {}) {
  return new Request(`https://edge${path}`, {
    method: "POST",
    headers: {
      "content-type": "application/json",
      accept: "application/json, text/event-stream",
      "mcp-protocol-version": "2025-06-18",
    },
    body: typeof message === "string" ? message : JSON.stringify(message),
    ...init,
  });
}

const initialize = {
  jsonrpc: "2.0",
  id: 0,
  method: "initialize",
  params: { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "client", version: "1" } },
};

const notify = (arguments_, id = 2) => ({
  jsonrpc: "2.0",
  id,
  method: "tools/call",
  params: { name: "notify", arguments: arguments_ },
});

test("the device endpoint completes the Streamable HTTP handshake and sends one push", async (t) => {
  const env = await pairedEnv();
  const deliveries = captureDeliveries(t);

  const init = await handleMCP(post("/mcp/realkey1", initialize), env);
  assert.equal(init.status, 200);
  assert.match(init.headers.get("content-type"), /^application\/json/);
  const hello = await init.json();
  assert.equal(hello.id, 0);
  assert.equal(hello.result.protocolVersion, "2025-06-18");
  assert.deepEqual(hello.result.capabilities, { tools: { listChanged: false } });
  assert.equal(hello.result.serverInfo.name, "drel");
  assert.match(hello.result.instructions, /notify/);

  const ready = await handleMCP(post("/mcp/realkey1", { jsonrpc: "2.0", method: "notifications/initialized" }), env);
  assert.equal(ready.status, 202);
  assert.equal(await ready.text(), "");

  const list = await handleMCP(post("/mcp/realkey1", { jsonrpc: "2.0", id: 1, method: "tools/list" }), env);
  const tools = (await list.json()).result.tools;
  assert.equal(tools.length, 1);
  assert.equal(tools[0].name, "notify");
  // Bark's argument names, so a prompt written for Bark carries over, and no
  // device_key on the device endpoint: the URL already names the recipient.
  assert.deepEqual(
    Object.keys(tools[0].inputSchema.properties).sort(),
    ["badge", "body", "call", "copy", "group", "icon", "image", "isArchive", "level", "markdown", "sound", "subtitle", "title", "ttl", "url", "volume"]
  );
  assert.deepEqual(tools[0].inputSchema.required, []);

  const sent = await handleMCP(post("/mcp/realkey1", notify({
    title: "Build ready", body: "Open the report", group: "ci", call: "1", ttl: 600, badge: 1,
  })), env);
  const result = (await sent.json()).result;
  assert.equal(result.isError, false);
  assert.equal(result.content[0].text, "Notification sent successfully");
  assert.equal(deliveries.length, 1, "one tool call reaches APNs exactly once");
  const payload = deliveries[0].body;
  assert.equal(payload.aps.alert.title, "Build ready");
  assert.equal(payload.aps.alert.body, "Open the report");
  assert.equal(payload.aps["thread-id"], "ci");
  // Bark spells booleans as "1"; the app decodes strict JSON types.
  assert.equal(payload.call, true);
  assert.equal(payload.ttl, 600);
  assert.equal(payload.badge, 1);
  // The official surface never mints a source-channel tag.
  assert.equal(payload.drelSourceChannel, undefined);

  const pong = await handleMCP(post("/mcp/realkey1", { jsonrpc: "2.0", id: 3, method: "ping" }), env);
  assert.deepEqual((await pong.json()).result, {});
});

test("the generic endpoint takes the recipient from a device_key argument", async (t) => {
  const env = await pairedEnv("realkey1");
  const deliveries = captureDeliveries(t);

  const list = await handleMCP(post("/mcp", { jsonrpc: "2.0", id: 1, method: "tools/list" }), env);
  const schema = (await list.json()).result.tools[0].inputSchema;
  assert.deepEqual(schema.required, ["device_key"]);
  assert.equal(schema.properties.device_key.type, "string");

  const missing = await handleMCP(post("/mcp", notify({ title: "t", body: "b" })), env);
  const missingResult = (await missing.json()).result;
  assert.equal(missingResult.isError, true);
  assert.match(missingResult.content[0].text, /device_key is required/);
  assert.equal(deliveries.length, 0);

  const sent = await handleMCP(post("/mcp", notify({ device_key: "realkey1", body: "generic endpoint" })), env);
  assert.equal((await sent.json()).result.isError, false);
  assert.equal(deliveries.length, 1);
  assert.equal(deliveries[0].body.aps.alert.body, "generic endpoint");

  const unknown = await handleMCP(post("/mcp", notify({ device_key: "nobody", body: "b" }, 9)), env);
  const unknownResult = (await unknown.json()).result;
  assert.equal(unknownResult.isError, true);
  assert.match(unknownResult.content[0].text, /Failed to send notification: no paired recipient \(code 404\)/);
});

test("the URL key wins over a device_key argument, like Bark", async (t) => {
  const env = await pairedEnv("realkey1");
  const deliveries = captureDeliveries(t);
  const sent = await handleMCP(post("/mcp/realkey1", notify({ device_key: "nobody", body: "url wins" })), env);
  assert.equal((await sent.json()).result.isError, false);
  assert.equal(deliveries.length, 1);
  assert.equal(deliveries[0].body.aps.alert.body, "url wins");
});

test("markdown replaces the plain body and internal fields never pass through", async (t) => {
  const env = await pairedEnv();
  const deliveries = captureDeliveries(t);
  const sent = await handleMCP(post("/mcp/realkey1", notify({
    body: "plain text",
    markdown: "## Deployed\n\n- [x] build 42",
    level: "timeSensitive",
    // None of these are `notify` arguments; a tool call must not reach them.
    drelSourceChannel: "drel.selfhosted.https://evil.example",
    appId: "com.evil",
    route: "/x",
    approval: { actions: [{ name: "ok" }] },
  })), env);
  assert.equal((await sent.json()).result.isError, false);
  const payload = deliveries[0].body;
  assert.equal(payload.aps.alert.body, "## Deployed\n\n- [x] build 42");
  assert.equal(payload.markdown, "## Deployed\n\n- [x] build 42");
  assert.equal(payload.aps["interruption-level"], "time-sensitive");
  for (const field of ["drelSourceChannel", "appId", "route", "approval", "drelEnvelope"]) {
    assert.equal(payload[field], undefined, `${field} must not pass through a tool call`);
  }
});

test("a tool call with nothing to say, or a bad level, is a tool error", async (t) => {
  const env = await pairedEnv();
  const deliveries = captureDeliveries(t);
  const empty = await handleMCP(post("/mcp/realkey1", notify({ group: "ci" })), env);
  const emptyResult = (await empty.json()).result;
  assert.equal(emptyResult.isError, true);
  assert.match(emptyResult.content[0].text, /needs a title, a body or markdown/);

  const level = await handleMCP(post("/mcp/realkey1", notify({ body: "b", level: "critical" })), env);
  const levelResult = (await level.json()).result;
  assert.equal(levelResult.isError, true);
  assert.match(levelResult.content[0].text, /level must be one of/);
  assert.equal(deliveries.length, 0);
});

test("an unknown key fails the handshake instead of the first send", async (t) => {
  const env = await pairedEnv("realkey1");
  const deliveries = captureDeliveries(t);
  for (const message of [initialize, { jsonrpc: "2.0", id: 1, method: "tools/list" }, notify({ body: "b" })]) {
    const response = await handleMCP(post("/mcp/typo-key", message), env);
    assert.equal(response.status, 200);
    const body = await response.json();
    assert.equal(body.error.code, -32001);
    assert.match(body.error.message, /no paired recipient/);
  }
  // A notification is never answered, even for an unknown key.
  const ready = await handleMCP(post("/mcp/typo-key", { jsonrpc: "2.0", method: "notifications/initialized" }), env);
  assert.equal(ready.status, 202);
  assert.equal(deliveries.length, 0);
});

test("protocol errors are JSON-RPC errors and non-POST verbs are refused", async (t) => {
  const env = await pairedEnv();
  captureDeliveries(t);

  const parse = await handleMCP(post("/mcp/realkey1", "{not-json"), env);
  assert.equal(parse.status, 200);
  assert.equal((await parse.json()).error.code, -32700);

  const method = await handleMCP(post("/mcp/realkey1", { jsonrpc: "2.0", id: 1, method: "resources/list" }), env);
  assert.equal((await method.json()).error.code, -32601);

  const tool = await handleMCP(post("/mcp/realkey1", { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "email" } }), env);
  assert.equal((await tool.json()).error.code, -32602);

  const args = await handleMCP(post("/mcp/realkey1", { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "notify", arguments: "body=x" } }), env);
  assert.equal((await args.json()).error.code, -32602);

  const type = await handleMCP(post("/mcp/realkey1", initialize, { headers: { "content-type": "text/plain" } }), env);
  // text/plain is what browser and CLI clients send when they cannot set JSON.
  assert.equal(type.status, 200);

  const media = await handleMCP(post("/mcp/realkey1", initialize, { headers: { "content-type": "application/x-www-form-urlencoded" } }), env);
  assert.equal(media.status, 415);

  // No session and no server-initiated stream: the transport allows 405.
  for (const verb of ["GET", "DELETE"]) {
    const refused = await handleMCP(new Request("https://edge/mcp/realkey1", { method: verb }), env);
    assert.equal(refused.status, 405, verb);
    assert.equal(refused.headers.get("allow"), "POST");
  }
  const options = await handleMCP(new Request("https://edge/mcp", { method: "OPTIONS" }), env);
  assert.equal(options.status, 204);
});

test("batches answer in order and a notification-only batch is accepted", async (t) => {
  const env = await pairedEnv();
  captureDeliveries(t);
  const batch = await handleMCP(post("/mcp/realkey1", [
    { jsonrpc: "2.0", method: "notifications/initialized" },
    { jsonrpc: "2.0", id: "a", method: "ping" },
    { jsonrpc: "2.0", id: "b", method: "tools/list" },
  ]), env);
  const replies = await batch.json();
  assert.deepEqual(replies.map((reply) => reply.id), ["a", "b"]);

  const quiet = await handleMCP(post("/mcp/realkey1", [{ jsonrpc: "2.0", method: "notifications/cancelled" }]), env);
  assert.equal(quiet.status, 202);

  const empty = await handleMCP(post("/mcp/realkey1", []), env);
  assert.equal((await empty.json()).error.code, -32600);
});

test("protocol version falls back to the newest supported and an SSE-only client gets SSE", async (t) => {
  const env = await pairedEnv();
  captureDeliveries(t);
  const old = await handleMCP(post("/mcp/realkey1", { ...initialize, params: { ...initialize.params, protocolVersion: "2024-11-05" } }), env);
  assert.equal((await old.json()).result.protocolVersion, "2024-11-05");
  const future = await handleMCP(post("/mcp/realkey1", { ...initialize, params: { ...initialize.params, protocolVersion: "2099-01-01" } }), env);
  assert.equal((await future.json()).result.protocolVersion, "2025-06-18");

  const sse = await handleMCP(new Request("https://edge/mcp/realkey1", {
    method: "POST",
    headers: { "content-type": "application/json", accept: "text/event-stream" },
    body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "ping" }),
  }), env);
  assert.match(sse.headers.get("content-type"), /^text\/event-stream/);
  assert.equal(await sse.text(), 'event: message\ndata: {"jsonrpc":"2.0","id":1,"result":{}}\n\n');
});

test("no session is issued and other paths are left to the caller", async (t) => {
  const env = await pairedEnv();
  captureDeliveries(t);
  const init = await handleMCP(post("/mcp/realkey1", initialize), env);
  assert.equal(init.headers.get("mcp-session-id"), null);

  assert.equal(await handleMCP(new Request("https://edge/realkey1/Title/Body"), env), null);
  assert.equal(await handleMCP(new Request("https://edge/mcp/realkey1/extra"), env), null);
  assert.equal(await handleMCP(new Request("https://edge/push", { method: "POST" }), env), null);
});

test("the notify schema is exported for the docs and the app example", () => {
  assert.deepEqual(notifyToolInputSchema(true).required, ["device_key"]);
  assert.deepEqual(notifyToolInputSchema(false).required, []);
  assert.equal(notifyToolInputSchema(false).properties.level.enum.join(","), "active,passive,timeSensitive");
});

test("the worker's fetch handler serves /mcp before the Bark surface", async () => {
  const handler = (await import("../src/index.js")).default;
  const env = {
    DREL_PUSH_AT_EDGE: "1",
    APNS_KEY_ID: "KEY123",
    APNS_TEAM_ID: "TEAM",
    APNS_TOPIC: "com.webbridgekit.superapp",
    UPSTREAM_ORIGIN: "",
  };
  const rpcPOST = (path, message) => new Request(`https://api.drel.app${path}`, {
    method: "POST",
    headers: { "content-type": "application/json", accept: "application/json, text/event-stream" },
    body: JSON.stringify(message),
  });

  // The generic endpoint needs no registry: a ping answers on its own.
  const ping = await handler.fetch(rpcPOST("/mcp", { jsonrpc: "2.0", id: 1, method: "ping" }), env);
  assert.deepEqual(await ping.json(), { jsonrpc: "2.0", id: 1, result: {} });

  // Before the MCP route existed this request read as a Bark path and
  // answered "no paired recipient" for a device called "mcp".
  const init = await handler.fetch(rpcPOST("/mcp/typo-key", initialize), env);
  assert.equal((await init.json()).error.code, -32001);

  const nested = await handler.fetch(new Request("https://api.drel.app/mcp/typo-key/extra"), env);
  assert.equal(nested.status, 404);

  const off = await handler.fetch(rpcPOST("/mcp", { jsonrpc: "2.0", id: 1, method: "ping" }), { ...env, DREL_PUSH_AT_EDGE: "0" });
  assert.equal(off.status, 404, "the MCP surface follows the edge push flag");
});
