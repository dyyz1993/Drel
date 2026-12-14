const HOP_BY_HOP_REQUEST_HEADERS = [
  "connection",
  "keep-alive",
  "proxy-authenticate",
  "proxy-authorization",
  "te",
  "trailer",
  "transfer-encoding"
];

import { ManagedPushRegistry, handleManagedPush } from "./managed-push.js";
import { handleSdkLab } from "./sdk-lab.js";
import { handleMCP } from "./mcp.js";
import {
  GatewayManifestRegistry,
  gatewaySignerIsReady,
  gatewayPublicKey,
  signGatewayManifest,
} from "./gateway.js";
import { OFFICIAL_MANIFESTS, OPTIONAL_AUDIO_MANIFESTS } from "./official-manifests.js";
import {
  ApprovalRegistry,
  OfficialPushRegistry,
  handleOfficialPush,
  pushAtEdgeEnabled,
  edgeSignerReady,
} from "./official-push.js";

export { ManagedPushRegistry, GatewayManifestRegistry, OfficialPushRegistry, ApprovalRegistry };

// The SDK Lab page (https://drel.app/lab/v1/) calls the push and approval
// endpoints from the browser with `fetch`. A cross-origin POST with a JSON
// body is preceded by a preflight; without these headers the browser stops
// the request before it is sent, and the lab's 发送测试推送 button does
// nothing. Exact origins only: these routes carry a device key, so no `*`.
const LAB_ORIGINS = new Set(["https://drel.app", "https://www.drel.app"]);
const LAB_PREFLIGHT_PATHS = ["/push", "/api/v1/approvals/"];

function labOrigin(request) {
  const origin = request.headers.get("origin") || "";
  return LAB_ORIGINS.has(origin) ? origin : null;
}

function labCorsHeaders(request) {
  const origin = labOrigin(request);
  if (!origin) return {};
  return {
    "access-control-allow-origin": origin,
    "access-control-allow-methods": "POST, GET, OPTIONS",
    "access-control-allow-headers": "Content-Type, Authorization",
    "access-control-max-age": "86400",
    vary: "Origin",
  };
}

/// The routes the lab page calls from the browser: the push surface (JSON
/// `POST /push` and the Bark-compatible `GET /:deviceKey/:title/:body`) and
/// the approval endpoints. Everything else keeps its current behaviour.
export function labPreflightPath(pathname) {
  if (pathname === "/push") return true;
  if (pathname.startsWith("/api/v1/approvals/")) return true;
  // Bark-compatible short URL: `/:deviceKey/:title/:body` — exactly three
  // non-empty segments. Known non-Bark prefixes are excluded so a nested
  // path under them never reads as a device key.
  const NON_BARK_PREFIXES = ["/api/", "/ws/", "/lab/", "/skills", "/.well-known/"];
  if (NON_BARK_PREFIXES.some((prefix) => pathname.startsWith(prefix))) return false;
  return pathname.split("/").filter(Boolean).length === 3;
}

/// Answers a lab preflight, or returns null when the request is not one.
export function handleLabPreflight(request) {
  if (request.method !== "OPTIONS") return null;
  if (!labOrigin(request)) return null;
  if (!labPreflightPath(new URL(request.url).pathname)) return null;
  return new Response(null, { status: 204, headers: labCorsHeaders(request) });
}

/// Adds the lab's CORS headers to a real response so the browser accepts it
/// after the preflight passed. Only for the lab's routes and origins.
function withLabCors(request, response) {
  if (!labOrigin(request)) return response;
  if (!labPreflightPath(new URL(request.url).pathname)) return response;
  const headers = new Headers(response.headers);
  for (const [name, value] of Object.entries(labCorsHeaders(request))) {
    headers.set(name, value);
  }
  return new Response(response.body, {
    status: response.status,
    statusText: response.statusText,
    headers,
  });
}

function officialManifestsFor(request) {
  const supportsAudio = new URL(request.url).searchParams.getAll('supportedActions').includes('audioLevel');
  return supportsAudio ? [...OFFICIAL_MANIFESTS, ...OPTIONAL_AUDIO_MANIFESTS] : OFFICIAL_MANIFESTS;
}
async function signedOfficialManifests(env, request) {
  return Promise.all(officialManifestsFor(request).map((manifest) => signGatewayManifest(env, manifest)));
}

function mergeOfficialManifests(manifests, signedOfficial, request) {
  const supportsAudio = new URL(request.url).searchParams.getAll("supportedActions").includes("audioLevel");
  const merged = new Map(
    signedOfficial.map((manifest) => [manifest.appId, manifest])
  );
  for (const manifest of manifests) {
    if (!supportsAudio && manifest.capabilities_v2?.some((capability) => capability.action === "audioLevel")) continue;
    if (!merged.has(manifest.appId)) merged.set(manifest.appId, manifest);
  }
  return [...merged.values()].sort((left, right) =>
    String(left.appId).localeCompare(String(right.appId))
  );
}

function gatewayJSON(body, init = {}) {
  const headers = new Headers(init.headers);
  headers.set("cache-control", "no-store");
  headers.set("x-content-type-options", "nosniff");
  headers.set("x-drel-api-proxy", "edge");
  return Response.json(body, { ...init, headers });
}

function upstreamURL(requestURL, origin) {
  const inbound = new URL(requestURL);
  const upstream = new URL(origin);
  upstream.pathname = inbound.pathname;
  upstream.search = inbound.search;
  return upstream;
}

function forwardedHeaders(request, upstream, originalHost) {
  const headers = new Headers(request.headers);
  for (const name of HOP_BY_HOP_REQUEST_HEADERS) headers.delete(name);

  // fetch() derives Host from the upstream URL. Preserve the public host only
  // as forwarding metadata for logs and future origin-side validation.
  headers.delete("host");
  headers.set("x-forwarded-host", originalHost);
  headers.set("x-forwarded-proto", "https");
  headers.set("x-drel-api-proxy", "1");
  return headers;
}

function proxyError() {
  return Response.json(
    { code: 502, message: "Drel API is temporarily unavailable." },
    {
      status: 502,
      headers: {
        "cache-control": "no-store",
        "x-drel-api-proxy": "edge"
      }
    }
  );
}

export default {
  async fetch(request, env) {
    const preflight = handleLabPreflight(request);
    if (preflight) return preflight;

    const response = await route(request, env);
    return withLabCors(request, response);
  }
};

async function route(request, env) {
  const managedResponse = await handleManagedPush(request, env);
  if (managedResponse) return managedResponse;

  // The gateway routes are served at the edge when a signing key is
  // configured; otherwise the request falls through to the upstream so a
  // deployment without a key keeps working exactly as before.
  const gatewayResponse = await handleGateway(request, env);
  if (gatewayResponse) return gatewayResponse;

  // SDK Lab feedback (issue #50) is always served at the edge; it needs the
  // paired device registry and the SDK_FEEDBACK D1 binding.
  const sdkLabResponse = await handleSdkLab(request, env);
  if (sdkLabResponse) return sdkLabResponse;

  // The official push surface moves to the edge only when DREL_PUSH_AT_EDGE
  // is exactly "1". With the flag off (or without the APNs credential) every
  // request keeps flowing to the upstream proxy, which makes the rollout —
  // and the rollback — a one-variable change.
  if (pushAtEdgeEnabled(env)) {
    // The MCP surface shares the official push registry and comes first, so
    // /mcp/<key> never reads as a Bark path.
    const mcpResponse = await handleMCP(request, env);
    if (mcpResponse) return mcpResponse;

    const edgeResponse = await handleOfficialPush(request, env);
    if (edgeResponse) return edgeResponse;
  }

  // With no upstream configured the Worker is the whole API: unmatched
  // paths answer a clean 404 instead of a 502 from fetching an undefined
  // origin. This is the Swift-backend-decommission posture — every surface
  // that carried real traffic is served above this line.
  if (!env.UPSTREAM_ORIGIN) {
    return Response.json(
      { code: 404, message: "Not found. The Drel API is served entirely at the edge." },
      {
        status: 404,
        headers: {
          "cache-control": "no-store",
          "x-drel-api-proxy": "edge"
        }
      }
    );
  }

  const publicURL = new URL(request.url);
  let upstream;
  try {
    upstream = upstreamURL(request.url, env.UPSTREAM_ORIGIN);
  } catch {
    return proxyError();
  }

  try {
    const response = await fetch(upstream, {
      method: request.method,
      headers: forwardedHeaders(request, upstream, publicURL.host),
      body: request.method === "GET" || request.method === "HEAD" ? undefined : request.body,
      redirect: "manual"
    });

    // A WebSocket upgrade carries a WebSocket handle on the response; return
    // it untouched so reconstructing Response does not drop that handle.
    if (request.headers.get("upgrade")?.toLowerCase() === "websocket") {
      return response;
    }

    // API responses must never be cached at the edge. The original streaming
    // body is retained, so SSE remains streaming through the proxy.
    const headers = new Headers(response.headers);
    headers.set("cache-control", "no-store");
    headers.set("x-drel-api-proxy", "edge");
    headers.set("x-content-type-options", "nosniff");
    return new Response(response.body, {
      status: response.status,
      statusText: response.statusText,
      headers
    });
  } catch {
    return proxyError();
  }
}

/**
 * Serve the gateway routes from the edge.
 *
 * Returns null when the route is not a gateway route, so the caller can fall
 * through to the upstream proxy.
 */
export async function handleGateway(request, env) {
  const url = new URL(request.url);
  const path = url.pathname;

  if (path === "/api/v1/gateway" && request.method === "GET") {
    if (!gatewaySignerIsReady(env)) return null;
    const baseURL = env.GATEWAY_PUBLIC_BASE_URL || new URL(request.url).origin;
    return gatewayJSON({
      id: env.GATEWAY_ID || "drel-gateway",
      name: env.GATEWAY_NAME || "Drel Gateway",
      baseURL,
      healthPath: "/health",
      manifestPath: "/api/v1/html-apps",
      publicKeyID: env.GATEWAY_KEY_ID,
      publicKey: await gatewayPublicKey(env),
    });
  }

  if (path === "/api/v1/html-apps" || path.startsWith("/api/v1/html-apps/")) {
    if (!gatewaySignerIsReady(env)) return null;
    const requestedAppID = path.startsWith("/api/v1/html-apps/")
      ? decodeURIComponent(path.slice("/api/v1/html-apps/".length))
      : null;
    const official = requestedAppID
      ? officialManifestsFor(request).find((manifest) => manifest.appId === requestedAppID)
      : null;
    if (official && request.method === "GET") {
      return gatewayJSON(await signGatewayManifest(env, official));
    }

    const namespace = env.GATEWAY_MANIFEST_REGISTRY;
    if (!namespace) {
      if (path === "/api/v1/html-apps" && request.method === "GET") {
        return gatewayJSON({
          manifests: await signedOfficialManifests(env, request),
        });
      }
      return null;
    }
    // A Durable Object namespace is addressed by a DurableObjectId, not by a
    // plain string.
    const id = namespace.idFromName("html-app-gateway-v1");
    try {
      const response = await namespace.get(id).fetch(request);
      if (path === "/api/v1/html-apps" && request.method === "GET") {
        if (!response.ok) {
          return gatewayJSON({
            manifests: await signedOfficialManifests(env, request),
          });
        }
        const body = await response.json();
        const signedOfficial = await signedOfficialManifests(env, request);
        return gatewayJSON({
          manifests: mergeOfficialManifests(body.manifests ?? [], signedOfficial, request),
        });
      }
      return response;
    } catch {
      if (path === "/api/v1/html-apps" && request.method === "GET") {
        return gatewayJSON({
          manifests: await signedOfficialManifests(env, request),
        });
      }
      return null;
    }
  }

  return null;
}

