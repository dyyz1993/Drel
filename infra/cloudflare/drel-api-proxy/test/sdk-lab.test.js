import test from "node:test";
import assert from "node:assert/strict";

import { handleSdkFeedback, handleSdkLab, sanitizePayload, validateFeedback } from "../src/sdk-lab.js";

const PAIRED = new Set(["device_key_123"]);

function registryNamespace(available = true) {
  if (!available) return undefined;
  return {
    idFromName: () => "official-push-v1",
    get: () => ({
      fetch: async (url) => {
        const key = new URL(url).searchParams.get("key");
        return PAIRED.has(key) ? new Response("{}", { status: 200 }) : new Response("", { status: 404 });
      },
    }),
  };
}

function feedbackStore() {
  const inserts = [];
  const statements = [];
  const store = {
    inserts,
    statements,
    prepare(sql) {
      statements.push(sql);
      return {
        bind(...args) {
          return {
            async first() {
              if (sql.includes("COUNT(*)")) return { count: inserts.length };
              return null;
            },
            async run() {
              inserts.push({ sql, args });
            },
          };
        },
      };
    },
  };
  return store;
}

function env({ paired = true, store = feedbackStore() } = {}) {
  return { OFFICIAL_PUSH_REGISTRY: registryNamespace(paired), SDK_FEEDBACK: store ?? undefined };
}

function report(body, { headers = {}, key = "device_key_123", raw } = {}) {
  const requestHeaders = { "content-type": "application/json", ...headers };
  if (key !== null) requestHeaders.authorization = `Bearer ${key}`;
  return new Request("https://api.drel.app/api/v1/sdk-feedback", {
    method: "POST",
    headers: requestHeaders,
    body: raw ?? JSON.stringify(body),
  });
}

const validBody = {
  appVersion: "1.5.8",
  build: "180",
  sdkVersion: "1.4.6",
  os: "iOS 18.7.3",
  deviceModel: "iPhone 13",
  entries: [
    { action: "pickImage", direction: "in", status: "ok", durationMs: 12, payload: JSON.stringify({ source: "library", deviceKey: "abc", url: "https://p-x.vot/__grant?t=secret.sig&x=1" }) },
    { action: "pickImage", direction: "out", status: "ok", durationMs: 340, payload: { files: [{ url: "wbk-blob://tok/a.jpg", token: "zzz" }] } },
  ],
  message: "相机方向不对",
};

test("feedback rejects missing, malformed and unpaired device keys without touching storage", async () => {
  const store = feedbackStore();
  const missing = await handleSdkFeedback(report(validBody, { key: null }), env({ store }));
  assert.equal(missing.status, 401);
  assert.equal((await missing.json()).error, "Missing device key");

  const malformed = await handleSdkFeedback(report(validBody, { key: "bad key!" }), env({ store }));
  assert.equal(malformed.status, 401);
  assert.equal((await malformed.json()).error, "Invalid device key");

  const unpaired = await handleSdkFeedback(report(validBody, { key: "device_key_999" }), env({ store }));
  assert.equal(unpaired.status, 401);

  const noRegistry = await handleSdkFeedback(report(validBody), env({ paired: false, store }));
  assert.equal(noRegistry.status, 503);
  assert.equal(store.inserts.length, 0, "nothing is stored before authentication succeeds");
});

test("feedback answers 503 when the D1 binding is missing", async () => {
  const response = await handleSdkFeedback(report(validBody), env({ store: null }));
  assert.equal(response.status, 503);
  assert.equal((await response.json()).error, "feedback store unavailable");
});

test("feedback rejects oversized and malformed bodies", async () => {
  const store = feedbackStore();
  const declared = await handleSdkFeedback(report(validBody, { headers: { "content-length": String(70 * 1024) } }), env({ store }));
  assert.equal(declared.status, 413);

  const oversized = await handleSdkFeedback(report(null, { raw: JSON.stringify({ ...validBody, message: "x".repeat(70 * 1024) }) }), env({ store }));
  assert.equal(oversized.status, 413);

  const invalidJSON = await handleSdkFeedback(report(null, { raw: "{" }), env({ store }));
  assert.equal(invalidJSON.status, 400);
  assert.equal((await invalidJSON.json()).error, "body must be valid JSON");

  const noEntries = await handleSdkFeedback(report({ ...validBody, entries: "none" }), env({ store }));
  assert.equal(noEntries.status, 400);

  const badDirection = await handleSdkFeedback(report({ ...validBody, entries: [{ action: "share", direction: "sideways", status: "ok" }] }), env({ store }));
  assert.equal(badDirection.status, 400);
  assert.match((await badDirection.json()).error, /direction/);
  assert.equal(store.inserts.length, 0);
});

test("feedback stores a redacted, truncated report and returns 201 with an id", async () => {
  const store = feedbackStore();
  const bigPayload = "A".repeat(40 * 1024);
  const response = await handleSdkFeedback(
    report({ ...validBody, entries: [...validBody.entries, { action: "photo", direction: "out", status: "ok", payload: { base64: bigPayload, apiKey: "k" } }] }),
    env({ store })
  );
  assert.equal(response.status, 201);
  const { id } = await response.json();
  assert.match(id, /^[0-9a-f-]{36}$/);

  assert.equal(store.inserts.length, 1);
  const { sql, args } = store.inserts[0];
  assert.match(sql, /INSERT INTO sdk_feedback/);
  assert.equal(args[0], id);
  assert.equal(args[1].length, 64, "device key is stored only as a sha-256 hash");
  assert.notEqual(args[1], "device_key_123");
  assert.equal(args[2], "1.5.8");
  assert.equal(args[6], "iPhone 13");
  assert.equal(args[8], "相机方向不对");

  const entries = JSON.parse(args[7]).map((entry) => ({ ...entry, payload: entry.payloadTruncated ? entry.payload : JSON.parse(entry.payload) }));
  assert.equal(entries.length, 3);
  assert.match(args[7], /"payload":"\{/, "payload is stored as text, never as a nested document");
  assert.equal(entries[0].payload.deviceKey, "[redacted]");
  assert.equal(entries[0].payload.url, "https://p-x.vot/__grant?[redacted]", "one-time grant queries never reach storage");
  assert.equal(entries[0].durationMs, 12);
  assert.equal(entries[1].payload.files[0].token, "[redacted]");
  assert.equal(entries[1].payload.files[0].url, "wbk-blob://tok/a.jpg");
  assert.match(entries[2].payload, /"apiKey":"\[redacted\]"/);
  assert.equal(entries[2].payloadTruncated, true);
  assert.ok(entries[2].payloadOriginalBytes > 16 * 1024);
  assert.match(entries[2].payload, /omitted \d+ bytes/);
  assert.ok(entries[2].payload.length < 16 * 1024 + 64, "stored text stays inside the 16 KB budget");
});

test("feedback rate limits the sixth report from one device within an hour", async () => {
  const target = env();
  for (let attempt = 0; attempt < 5; attempt += 1) {
    assert.equal((await handleSdkFeedback(report(validBody), target)).status, 201);
  }
  const sixth = await handleSdkFeedback(report(validBody), target);
  assert.equal(sixth.status, 429);
  assert.equal(sixth.headers.get("retry-after"), "3600");
  assert.equal(target.SDK_FEEDBACK.inserts.length, 5);
});

test("feedback only accepts POST and answers CORS preflight for the official site", async () => {
  const get = new Request("https://api.drel.app/api/v1/sdk-feedback", { method: "GET" });
  const methodNotAllowed = await handleSdkFeedback(get, env());
  assert.equal(methodNotAllowed.status, 405);

  const preflight = await handleSdkFeedback(
    new Request("https://api.drel.app/api/v1/sdk-feedback", { method: "OPTIONS", headers: { origin: "https://drel.app" } }),
    env()
  );
  assert.equal(preflight.status, 204);
  assert.equal(preflight.headers.get("access-control-allow-origin"), "https://drel.app");

  const foreign = await handleSdkFeedback(report(validBody, { headers: { origin: "https://evil.example" } }), env());
  assert.equal(foreign.headers.get("access-control-allow-origin"), null);
});

test("router only owns the feedback path", async () => {
  assert.equal(await handleSdkLab(new Request("https://api.drel.app/api/skills"), env()), null);
  assert.ok((await handleSdkLab(new Request("https://api.drel.app/api/v1/sdk-feedback", { method: "POST" }), env())) instanceof Response);
});

test("sanitizePayload redacts keys and grant queries in plain strings too", () => {
  const plain = sanitizePayload("GET https://p.vot/__grant?t=a.b&x=1 token=abc");
  assert.equal(plain.text, "GET https://p.vot/__grant?[redacted] token=abc");
  assert.equal(plain.truncated, false);
  const nested = sanitizePayload({ list: [{ accessToken: "x", note: "ok" }], depth: { secret: "s" } });
  assert.deepEqual(JSON.parse(nested.text), { list: [{ accessToken: "[redacted]", note: "ok" }], depth: { secret: "[redacted]" } });
});

test("validateFeedback drops unknown fields and bounds text", () => {
  const { value } = validateFeedback({ ...validBody, extra: "ignored", appVersion: "x".repeat(100) });
  assert.equal(value.appVersion.length, 32);
  assert.equal("extra" in value, false);
  assert.equal(value.entries[1].durationMs, 340);
  assert.equal(validateFeedback({ ...validBody, entries: new Array(201).fill(validBody.entries[0]) }).error, "entries exceeds 200");
});
