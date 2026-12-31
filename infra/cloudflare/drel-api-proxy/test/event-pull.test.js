import test from "node:test";
import assert from "node:assert/strict";
import worker from "../src/index.js";
import { OfficialPushRegistry } from "../src/official-push.js";

function fixture() {
  const kv = new Map();
  kv.put = kv.set;
  const env = { DREL_PUSH_AT_EDGE: "1", DREL_EVENT_PULL_ENABLED: "1" };
  const registry = new OfficialPushRegistry({ storage: { kv, get: k => kv.get(k) } }, env);
  env.OFFICIAL_PUSH_REGISTRY = { idFromName: name => name, get: () => registry };
  const origin = "https://api.drel.app";
  const call = (path, key, method = "POST") => worker.fetch(new Request(origin + path, {
    method, headers: key ? { authorization: "Bearer " + key } : {}
  }), env);
  const pull = (key = "device_A", suffix = "") => call("/api/v1/events/pull" + suffix, key);
  kv.set("device:device_A", { deviceToken: "AA".repeat(32), createdAt: 100 });
  kv.set("device:device_B", { deviceToken: "aa".repeat(32), createdAt: 100 });
  kv.set("device:device_C", { deviceToken: "bb".repeat(32), createdAt: 100 });
  return { env, kv, call, pull };
}

test("pull is opt-in, never waits and never returns caller-controlled message fields", async () => {
  const { env, kv, call, pull } = fixture();
  delete env.DREL_EVENT_PULL_ENABLED;
  assert.equal((await pull()).status, 404);
  env.DREL_EVENT_PULL_ENABLED = "1";
  assert.equal((await call("/api/v1/events/wait", "device_A")).status, 404);
  assert.equal((await call("/api/v1/events/pull", null)).status, 401);
  assert.equal((await pull("missing")).status, 401);
  assert.equal((await pull("device_A", "?since=-1")).status, 400);
  const empty = await (await pull()).json();
  assert.equal(empty.status, "empty");
  assert.equal(empty.quota.remaining, 29);
  kv.set("messages:device_A", [{ createDate: 90 }, { createDate: 123, id: "secret", fields: { body: "private" } }]);
  const result = await pull();
  assert.equal(result.headers.get("cache-control"), "no-store");
  const { quota, ...event } = await result.json();
  assert.deepEqual(event, { status: "accepted", acceptedAt: 123 });
  assert.equal(quota.remaining, 28);
  assert.equal((await (await pull("device_A", "?since=123")).json()).status, "empty");
  assert.equal((await (await pull("device_B")).json()).status, "empty");
  kv.get("device:device_A").createdAt = 124;
  assert.equal((await (await pull()).json()).status, "empty");
});

test("30 concurrent calls per APNs device per UTC day, unaffected inbox, independent device and reset", async t => {
  const { kv, call, pull } = fixture();
  const now = Date.UTC(2026, 11, 31, 23, 59, 50);
  const clock = t.mock.method(Date, "now", () => now);
  const batch = await Promise.all(Array.from({ length: 35 }, (_, i) => pull(i % 2 ? "device_A" : "device_B")));
  assert.equal(batch.filter(r => r.status === 200).length, 30);
  const blocked = batch.filter(r => r.status === 429);
  assert.equal(blocked.length, 5);
  assert.equal(blocked[0].headers.get("Retry-After"), "10");
  const body = await blocked[0].json();
  assert.deepEqual(body.quota, { limit: 30, remaining: 0, resetAt: now + 10000 });
  assert.equal(body.supportEmail, "support@drel.app");
  assert.match(body.selfHost, /drel-private$/);
  assert.equal((await call("/api/v1/messages/device_A", null, "GET")).status, 200);
  assert.equal((await pull("device_C")).headers.get("X-RateLimit-Remaining"), "29");
  clock.mock.mockImplementation(() => now + 10000);
  assert.equal((await pull()).headers.get("X-RateLimit-Remaining"), "29");
  assert.equal([...kv.keys()].filter(k => k.startsWith("pull-quota:")).length, 2);
});
