//
//  lab-cors.test.js
//  The SDK Lab page (https://drel.app/lab/v1/) calls push and the approval
//  endpoints from the browser with fetch. A cross-origin JSON POST is
//  preceded by a preflight; before this the Worker answered OPTIONS with a
//  bare 404, so the browser stopped the request and the lab's 发送测试推送
//  button did nothing.
//

import test from "node:test";
import assert from "node:assert/strict";

import handler, { handleLabPreflight, labPreflightPath } from "../src/index.js";

const LAB = "https://drel.app";

function edgeEnv(overrides = {}) {
  return {
    DREL_PUSH_AT_EDGE: "1",
    APNS_KEY_ID: "KEY123",
    APNS_TEAM_ID: "TEAM",
    APNS_AUTH_KEY_P8: [
      "-----BEGIN PRIVATE KEY-----",
      "MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwIBAQ==",
      "-----END PRIVATE KEY-----",
    ].join("\n"),
    APNS_TOPIC: "com.webbridgekit.superapp",
    ...overrides,
  };
}

function preflight(path, origin, method = "POST", headers = "content-type,authorization") {
  return new Request(`https://api.drel.app${path}`, {
    method: "OPTIONS",
    headers: {
      origin,
      "access-control-request-method": method,
      "access-control-request-headers": headers,
    },
  });
}

// ── Which paths are the lab's ──────────────────────────────────────────────

test("the lab's routes are push, the approval endpoints and the Bark short URL", () => {
  assert.equal(labPreflightPath("/push"), true);
  assert.equal(labPreflightPath("/api/v1/approvals/approval-42"), true);
  assert.equal(labPreflightPath("/ownerkey/Build%20ready/Inspect%20it"), true);
  assert.equal(labPreflightPath("/k/t/b/extra"), false, "four segments is not the Bark URL");
});

test("routes that are not the lab's are not treated as lab routes", () => {
  for (const path of [
    "/api/v1/gateway",
    "/api/v1/html-apps",
    "/api/v1/sdk-feedback",
    "/ws/stream",
    "/lab/v1/",
    "/skills/sensors",
    "/.well-known/apple-app-site-association",
    "/health",
    "/",
    "/push/extra",
    "/api/push/x/y",
  ]) {
    assert.equal(labPreflightPath(path), false, path);
  }
});

// ── Preflight ──────────────────────────────────────────────────────────────

test("a lab preflight on /push answers 204 with the exact origin and the headers fetch needs", async () => {
  const response = await handler.fetch(preflight("/push", LAB), edgeEnv({ UPSTREAM_ORIGIN: "" }));
  assert.equal(response.status, 204);
  assert.equal(response.headers.get("access-control-allow-origin"), LAB);
  assert.equal(response.headers.get("access-control-allow-methods"), "POST, GET, OPTIONS");
  assert.equal(response.headers.get("access-control-allow-headers"), "Content-Type, Authorization");
  assert.equal(response.headers.get("vary"), "Origin");
  assert.equal(await response.text(), "", "a preflight has no body");
});

test("a lab preflight on the approval endpoint and on the Bark URL answers 204 as well", async () => {
  for (const path of ["/api/v1/approvals/approval-42", "/ownerkey/Build%20ready/Inspect%20it"]) {
    const response = await handler.fetch(preflight(path, LAB, "GET"), edgeEnv({ UPSTREAM_ORIGIN: "" }));
    assert.equal(response.status, 204, path);
    assert.equal(response.headers.get("access-control-allow-origin"), LAB, path);
  }
});

test("www.drel.app is a lab origin too", async () => {
  const response = await handler.fetch(preflight("/push", "https://www.drel.app"), edgeEnv({ UPSTREAM_ORIGIN: "" }));
  assert.equal(response.status, 204);
  assert.equal(response.headers.get("access-control-allow-origin"), "https://www.drel.app");
});

test("a preflight from any other origin gets no CORS headers", async () => {
  for (const origin of [
    "https://evil.example",
    "https://drel.app.evil.example",
    "https://drelapp.com",
    "http://drel.app",
    "null",
    "",
  ]) {
    const response = await handler.fetch(preflight("/push", origin), edgeEnv({ UPSTREAM_ORIGIN: "" }));
    assert.notEqual(response.status, 204, `${origin} must not get a preflight answer`);
    assert.equal(response.headers.get("access-control-allow-origin"), null, origin);
    assert.equal(response.headers.get("access-control-allow-headers"), null, origin);
  }
});

test("a preflight without an Origin header is not answered", () => {
  const request = new Request("https://api.drel.app/push", { method: "OPTIONS" });
  assert.equal(handleLabPreflight(request), null);
});

test("a lab preflight on a path that is not a lab route is not answered", async () => {
  for (const path of ["/api/v1/gateway", "/api/v1/html-apps", "/ws/stream"]) {
    const response = await handler.fetch(preflight(path, LAB, "GET"), edgeEnv({ UPSTREAM_ORIGIN: "" }));
    assert.notEqual(response.status, 204, path);
    assert.equal(response.headers.get("access-control-allow-origin"), null, path);
  }
});

test("OPTIONS is the only method treated as a preflight", () => {
  const get = new Request("https://api.drel.app/push", { method: "GET", headers: { origin: LAB } });
  assert.equal(handleLabPreflight(get), null);
});

// ── Real responses ─────────────────────────────────────────────────────────

test("a real push response from the lab origin carries the CORS headers", async () => {
  const response = await handler.fetch(
    new Request("https://api.drel.app/push", {
      method: "POST",
      headers: { origin: LAB, "content-type": "application/json" },
      body: JSON.stringify({ deviceKey: "nobody", title: "t", body: "b" }),
    }),
    edgeEnv({ UPSTREAM_ORIGIN: "" })
  );
  // The key is not registered, so the push itself is refused; what matters
  // here is that the refusal is readable by the browser.
  assert.notEqual(response.status, 204);
  assert.equal(response.headers.get("access-control-allow-origin"), LAB);
  assert.equal(response.headers.get("vary"), "Origin");
  assert.match(response.headers.get("content-type") || "", /json/);
});

test("a push response to another origin carries no CORS headers", async () => {
  const response = await handler.fetch(
    new Request("https://api.drel.app/push", {
      method: "POST",
      headers: { origin: "https://evil.example", "content-type": "application/json" },
      body: JSON.stringify({ deviceKey: "nobody", title: "t", body: "b" }),
    }),
    edgeEnv({ UPSTREAM_ORIGIN: "" })
  );
  assert.equal(response.headers.get("access-control-allow-origin"), null);
});

test("requests without an Origin are untouched", async () => {
  const response = await handler.fetch(
    new Request("https://api.drel.app/push", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ deviceKey: "nobody", title: "t", body: "b" }),
    }),
    edgeEnv({ UPSTREAM_ORIGIN: "" })
  );
  assert.equal(response.headers.get("access-control-allow-origin"), null);
  assert.equal(response.headers.get("vary"), null);
});

test("a lab request to a route that is not a lab route gets no CORS headers", async () => {
  const response = await handler.fetch(
    new Request("https://api.drel.app/health", { headers: { origin: LAB } }),
    edgeEnv({ UPSTREAM_ORIGIN: "" })
  );
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("access-control-allow-origin"), null);
});
