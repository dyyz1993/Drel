// Extra entry point only for deployments made by Drel's OAuth client.
// The QR library is an embedded module, so no assets API token is needed.
import qr from "./qr-source.js";
import sequence from "./sequence-source.js";
import worker from "./index.js";
export { PrivateGateway } from "./index.js";

const site = "https://drel.app";
export default {
  async fetch(request, env, ctx) {
    const path = new URL(request.url).pathname;
    if (path === "/qr.js" && request.method === "GET") {
      return new Response(qr, { headers: { "Content-Type": "text/javascript; charset=utf-8" } });
    }
    if (path === "/sequence.svg" && request.method === "GET") {
      return new Response(sequence, { headers: { "Content-Type": "image/svg+xml", "Cache-Control": "public, max-age=86400" } });
    }
    const probe = path === "/health";
    const pairing = path === "/self-hosted/pairings" || path === "/self-hosted/pairing-status" ||
      path === "/self-hosted/sample";
    if ((!probe && !pairing) || request.headers.get("origin") !== site) return worker.fetch(request, env, ctx);
    const headers = {
      "Access-Control-Allow-Origin": site, "Access-Control-Allow-Methods": probe ? "GET" : "POST",
      "Access-Control-Allow-Headers": "Authorization", "Vary": "Origin", "Cache-Control": "no-store"
    };
    if (request.method === "OPTIONS") return new Response(null, { status: 204, headers });
    const response = await worker.fetch(request, env, ctx);
    if (probe && response.ok) return Response.json({ ...await response.json(), deployment: env.DEPLOYMENT }, { headers });
    const output = new Response(response.body, response);
    for (const [key, value] of Object.entries(headers)) output.headers.set(key, value);
    return output;
  }
};
