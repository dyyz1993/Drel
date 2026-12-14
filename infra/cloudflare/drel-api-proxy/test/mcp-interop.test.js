// Opt-in interop test. Set DREL_MCP_SDK_DIR to an unpacked
// @modelcontextprotocol/sdk (package root) and this drives the reference MCP
// client through a real HTTP session against a local stand-in of the Worker's
// MCP surface. The other tests speak JSON-RPC by hand; this proves the
// reference client agrees with the wire format.

import test from "node:test";
import assert from "node:assert/strict";
import { createServer } from "node:http";
import { spawn } from "node:child_process";
import { generateKeyPairSync } from "node:crypto";
import { fileURLToPath } from "node:url";
import path from "node:path";

import { OfficialPushRegistry } from "../src/official-push.js";
import { handleMCP } from "../src/mcp.js";

const here = path.dirname(fileURLToPath(import.meta.url));
const sdkDir = process.env.DREL_MCP_SDK_DIR || "";

test("the reference MCP client completes a session against the Worker surface", { skip: sdkDir ? false : "set DREL_MCP_SDK_DIR to an unpacked @modelcontextprotocol/sdk" }, async () => {
  const map = new Map();
  const registry = new OfficialPushRegistry({
    storage: {
      get: async (k) => map.get(k),
      put: async (k, v) => map.set(k, v),
      delete: async (k) => map.delete(k),
      has: async (k) => map.has(k),
    },
  }, {
    DREL_PUSH_AT_EDGE: "1",
    APNS_KEY_ID: "KEY123",
    APNS_TEAM_ID: "TEAM",
    APNS_AUTH_KEY_P8: "unused",
    APNS_TOPIC: "com.webbridgekit.superapp",
  });
  await registry.fetch(
    new Request("https://registry/device", {
      method: "PUT",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ deviceKey: "realkey1", deviceToken: "tok", platform: "iOS" }),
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
  const { privateKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
  const env = {
    DREL_EDGE_VERSION: "test",
    APNS_KEY_ID: "KEY123",
    APNS_TEAM_ID: "TEAM",
    APNS_AUTH_KEY_P8: privateKey.export({ format: "pem", type: "pkcs8" }),
    APNS_TOPIC: "com.webbridgekit.superapp",
    OFFICIAL_PUSH_REGISTRY: { idFromName: () => "test-id", get: () => registry },
  };

  const deliveries = [];
  const realFetch = globalThis.fetch;
  globalThis.fetch = async (url, init) => {
    deliveries.push(init?.body ? JSON.parse(init.body) : null);
    return { ok: true, status: 200, text: async () => "" };
  };

  let origin = "";
  const server = createServer(async (req, res) => {
    const chunks = [];
    for await (const chunk of req) chunks.push(chunk);
    const response = await handleMCP(new Request(`${origin}${req.url}`, {
      method: req.method,
      headers: req.headers,
      body: req.method === "GET" || req.method === "HEAD" ? undefined : Buffer.concat(chunks),
    }), env);
    res.writeHead(response.status, Object.fromEntries(response.headers));
    res.end(Buffer.from(await response.arrayBuffer()));
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  origin = `http://127.0.0.1:${server.address().port}`;

  // test/ → drel-api-proxy/ → cloudflare/ → infra/ → repository root
  const interop = path.resolve(here, "../../../../tools/verify-mcp-interop.mjs");
  // Async on purpose: the stand-in lives in this process, so a synchronous
  // spawn would block the event loop that has to answer the client.
  const run = (endpoint, extra) => new Promise((resolve) => {
    const child = spawn(process.execPath, [interop, `${origin}${endpoint}`, "--sdk", sdkDir, ...extra]);
    let stdout = "";
    let stderr = "";
    child.stdout.on("data", (chunk) => { stdout += chunk; });
    child.stderr.on("data", (chunk) => { stderr += chunk; });
    child.on("close", (status) => resolve({ status, stdout, stderr }));
  });

  try {
    // The device endpoint delivers one real push through the reference client.
    const device = await run("/mcp/realkey1", ["--send"]);
    assert.equal(device.status, 0, device.stdout + device.stderr);
    assert.match(device.stdout, /6 passed, 0 failed/);
    assert.equal(deliveries.length, 1, "one tool call must reach APNs exactly once");
    assert.equal(deliveries[0].aps.alert.title, "MCP interop check");

    // The generic endpoint is listed without a device_key to send with.
    const generic = await run("/mcp", []);
    assert.equal(generic.status, 0, generic.stdout + generic.stderr);
    assert.match(generic.stdout, /5 passed, 0 failed/);
    assert.equal(deliveries.length, 1, "listing tools must not deliver anything");
  } finally {
    server.close();
    globalThis.fetch = realFetch;
  }
});
