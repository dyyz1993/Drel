#!/usr/bin/env node
// Connects to a Drel MCP endpoint with the reference MCP client — the
// TypeScript SDK — and walks the handshake a real agent performs. The unit
// tests speak JSON-RPC by hand; this proves a genuine client agrees.
//
//   node tools/verify-mcp-interop.mjs <mcp-url> [--send] [--sdk <package-root>]
//
//   <mcp-url>        https://api.drel.app/mcp/<key>, or a local stand-in
//   --send           also calls `notify`, which delivers one real push
//   --sdk            an unpacked @modelcontextprotocol/sdk (its package root);
//                    without it the package is resolved the normal way
//
// Prints `N passed, M failed` and exits 1 when anything failed.

import path from "node:path";
import { pathToFileURL } from "node:url";

const args = process.argv.slice(2);
const sdkFlag = args.indexOf("--sdk");
const sdkRoot = sdkFlag >= 0 ? args[sdkFlag + 1] : "";
const endpoint = args.find((arg, index) => !arg.startsWith("--") && args[index - 1] !== "--sdk");
const send = args.includes("--send");

if (!endpoint || !/^https?:\/\//.test(endpoint) || (sdkFlag >= 0 && !sdkRoot)) {
  console.error("usage: node tools/verify-mcp-interop.mjs <mcp-url> [--send] [--sdk <package-root>]");
  process.exit(2);
}

let passed = 0;
const failures = [];
function check(name, ok, detail = "") {
  if (ok) {
    passed += 1;
    console.log(`  ok    ${name}`);
  } else {
    failures.push(name);
    console.log(`  FAIL  ${name}${detail ? ` — ${detail}` : ""}`);
  }
}

async function loadSDK() {
  if (!sdkRoot) {
    const client = await import("@modelcontextprotocol/sdk/client/index.js");
    const transport = await import("@modelcontextprotocol/sdk/client/streamableHttp.js");
    return { Client: client.Client, StreamableHTTPClientTransport: transport.StreamableHTTPClientTransport };
  }
  // The trailing separator keeps relative resolution inside dist/esm.
  const root = pathToFileURL(path.join(path.resolve(sdkRoot), "dist/esm") + path.sep);
  const client = await import(new URL("client/index.js", root));
  const transport = await import(new URL("client/streamableHttp.js", root));
  return { Client: client.Client, StreamableHTTPClientTransport: transport.StreamableHTTPClientTransport };
}

const deviceSpecific = /\/mcp\/[^/]+$/.test(endpoint);
const { Client, StreamableHTTPClientTransport } = await loadSDK();
const client = new Client({ name: "drel-interop", version: "0.0.0" });
let transport;

try {
  transport = new StreamableHTTPClientTransport(new URL(endpoint));
  await client.connect(transport);
  check("initialize + notifications/initialized", true);

  const server = client.getServerVersion();
  check("serverInfo.name is drel", server?.name === "drel", `got ${JSON.stringify(server)}`);

  const { tools } = await client.listTools();
  const notify = tools.find((tool) => tool.name === "notify");
  check("tools/list offers notify", Boolean(notify));
  const schema = notify?.inputSchema ?? {};
  const properties = Object.keys(schema.properties ?? {});
  check(
    "notify carries Bark's argument names",
    ["title", "body", "subtitle", "markdown", "level", "volume", "badge", "call", "sound", "icon", "image", "group", "isArchive", "ttl", "url", "copy"]
      .every((name) => properties.includes(name)),
    `got ${properties.join(",")}`
  );
  check(
    deviceSpecific ? "device endpoint needs no device_key" : "generic endpoint requires device_key",
    deviceSpecific
      ? !properties.includes("device_key")
      : (schema.required ?? []).includes("device_key")
  );

  if (send) {
    const result = await client.callTool({
      name: "notify",
      arguments: { title: "MCP interop check", body: "Sent through the reference MCP client", group: "Drel" },
    });
    const text = result?.content?.map((item) => item.text ?? "").join("") ?? "";
    check("notify reports success", result?.isError !== true && text === "Notification sent successfully", `got ${JSON.stringify(result)}`);
  }
} catch (error) {
  check("client session", false, String(error?.message ?? error));
} finally {
  await client.close().catch(() => {});
}

console.log(`Summary: ${passed} passed, ${failures.length} failed${send ? "" : " (no push sent; pass --send to deliver one)"}`);
if (failures.length) {
  console.log(`Failed: ${failures.join("; ")}`);
  process.exit(1);
}
