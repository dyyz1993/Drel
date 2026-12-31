import { AppError } from "./apps.js";

const versions = ["2025-11-25", "2025-06-18", "2025-03-26"];
const tools = [
  {
    name: "list_apps", description: "List current private app slugs, titles and versions on this pairing.",
    inputSchema: { type: "object", properties: {}, additionalProperties: false }
  },
  {
    name: "publish_offline_app",
    description: "Publish a self-contained HTML app to the paired iPhone and send an encrypted install notification. Include index.html and relative assets. No native permissions. Max 1 MiB decoded. Increase version for updates. Retrying identical input resends the notification.",
    inputSchema: {
      type: "object", additionalProperties: false, required: ["slug", "name", "version", "files"],
      properties: {
        slug: { type: "string", pattern: "^[a-z][a-z0-9-]{0,31}$" },
        name: { type: "string", minLength: 1, maxLength: 60 },
        version: { type: "integer", minimum: 1, maximum: 2147483647 },
        files: { type: "array", minItems: 1, maxItems: 64, items: {
          type: "object", additionalProperties: false, required: ["path", "content"],
          properties: {
            path: { type: "string", maxLength: 160, description: "Relative HTML, CSS, JS, JSON, TXT, image or WOFF2 path." },
            content: { type: "string" }, encoding: { type: "string", enum: ["utf8", "base64"], default: "utf8" }
          }
        } }
      }
    }
  }
];

export async function handleMCP(input, { list, publish }) {
  const { id, method, params } = input;
  const reply = body => Response.json({ jsonrpc: "2.0", id: id ?? null, ...body },
    { headers: { "cache-control": "no-store" } });
  const error = (code, message) => reply({ error: { code, message } });
  const result = value => reply({ result: value });
  if (input.jsonrpc !== "2.0" || typeof method !== "string" ||
      (id !== undefined && typeof id !== "string" && !Number.isSafeInteger(id))) {
    return error(-32600, "Invalid request");
  }
  if (id === undefined) return new Response(null, { status: 202 });
  switch (method) {
    case "initialize": return result({
      protocolVersion: versions.includes(params?.protocolVersion) ? params.protocolVersion : versions[0],
      capabilities: { tools: {} }, serverInfo: { name: "drel-private", version: "1.0.0" }
    });
    case "ping": return result({});
    case "tools/list": return result({ tools });
    case "tools/call": {
      try {
        let value;
        if (params?.name === "list_apps") value = { apps: list() };
        else if (params?.name === "publish_offline_app") value = await publish(params.arguments);
        else return error(-32602, "Unknown tool");
        return result({ content: [{ type: "text", text: JSON.stringify(value) }], structuredContent: value });
      } catch (e) {
        if (!(e instanceof AppError)) throw e;
        return result({ isError: true, content: [{ type: "text", text: e.message }] });
      }
    }
    default: return error(-32601, "Method not found");
  }
}
