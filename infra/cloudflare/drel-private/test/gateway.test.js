import assert from "node:assert/strict";
import { test } from "node:test";
import { createDecipheriv, createPublicKey, diffieHellman, generateKeyPairSync, hkdfSync } from "node:crypto";
import { Miniflare, convertV4MiniflareOptions } from "miniflare";
import { readFileSync } from "node:fs";

const cfg = JSON.parse(readFileSync("wrangler.jsonc"));
const origin = "https://private.example.com";
const secret = crypto.randomUUID();
const deviceKey = crypto.randomUUID();
const deviceToken = "ab".repeat(32);
const keys = generateKeyPairSync("x25519");
const encryptionPublicKey = keys.publicKey.export({ format: "jwk" }).x;

function decrypt(encoded) {
  const e = JSON.parse(Buffer.from(encoded, "base64url"));
  const publicKey = createPublicKey({ format: "jwk", key: { kty: "OKP", crv: "X25519", x: e.ephemeralPublicKey } });
  const shared = diffieHellman({ privateKey: keys.privateKey, publicKey });
  const context = [e.schema, e.messageID, e.createdAt, e.expiresAt].join("|");
  const key = hkdfSync("sha256", shared, "", context, 32);
  const data = Buffer.from(e.ciphertext, "base64url");
  const decipher = createDecipheriv("aes-256-gcm", key, data.subarray(0, 12));
  decipher.setAuthTag(data.subarray(-16));
  return JSON.parse(Buffer.concat([decipher.update(data.subarray(12, -16)), decipher.final()]));
}

function setup(t, outboundService, pairingSecret = secret) {
  const mf = new Miniflare(convertV4MiniflareOptions({
    modules: [cfg.main, "src/envelope.js", "src/pair.js"].map(path => ({ type: "ESModule", path })), compatibilityDate: cfg.compatibility_date,
    compatibilityFlags: cfg.compatibility_flags, bindings: { PAIRING_SECRET: pairingSecret },
    durableObjects: { GATEWAY: { className: "PrivateGateway", useSQLite: true } },
    outboundService
  }));
  t.after(() => mf.dispose());
  return (path, data, bearer, method = "POST") => mf.dispatchFetch(origin + path, {
    method, headers: { "content-type": "application/json", ...(bearer && { authorization: "Bearer " + bearer }) },
    body: data && JSON.stringify(data)
  });
}

test("configuration fails closed", async t => {
  const call = setup(t, () => { throw Error("no traffic"); }, "");
  assert.equal((await call("/self-hosted/pairings")).status, 503);
});

test("private pairing, encrypted delivery, isolated long poll and revoke", async t => {
  let alias, sent, reject = false;
  const call = setup(t, async request => {
    const url = new URL(request.url);
    assert.equal(url.origin, "https://api.drel.app");
    const raw = await request.text();
    assert.ok(!raw.includes(deviceKey) && !raw.includes(secret));
    const body = raw && JSON.parse(raw);
    switch (url.pathname) {
      case "/managed-push/pairings": return Response.json({ pairingToken: crypto.randomUUID() });
      case "/managed-push/register":
        alias = body.deviceKey;
        assert.equal(body.deviceToken, deviceToken);
        assert.equal(body.encryptionPublicKey, encryptionPublicKey);
        return Response.json({ deviceKey: alias, schema: "drel.managed-encrypted-push-registration.v1" });
      case "/managed-push/deliveries/" + alias:
        assert.deepEqual(Object.keys(body), ["drelEnvelope"]);
        sent = body.drelEnvelope;
        return Response.json({ code: 200 }, { status: reject ? 429 : 200 });
      case "/managed-push/unregister":
        assert.deepEqual(body, { deviceToken, deviceKey: alias });
        return Response.json({ removed: true });
      default: throw Error("Unknown upstream");
    }
  });
  const pair = "/self-hosted/pairings";
  const register = "/self-hosted/register";
  const wait = "/api/v1/events/wait";
  const get = path => call(path, undefined, undefined, "GET");
  assert.equal((await get("/.well-known/drel-push.json").then(r => r.json())).publicBaseURL, origin);
  assert.equal((await call(pair)).status, 401);
  const { pairingToken, waitToken, configurationURL } = await call(pair, null, secret).then(r => r.json());
  const checkPair = () => call("/self-hosted/pairing-status", null, waitToken);
  assert.equal(new URL(configurationURL).searchParams.get("token"), pairingToken);
  assert.ok(!configurationURL.includes(waitToken));
  assert.equal((await call("/self-hosted/pairing-status", null, pairingToken)).status, 410);
  assert.deepEqual(await (await checkPair()).json(), { status: "pending" });
  const input = { deviceKey, deviceToken, encryptionPublicKey, pairingToken };
  assert.equal((await call(register, input)).status, 200);
  assert.deepEqual(await (await checkPair()).json(), { status: "paired" });
  assert.equal((await call(register, input)).status, 401);
  assert.equal((await get("/self-hosted/recipients/" + deviceKey).then(r => r.json())).encryptionPublicKey, encryptionPublicKey);
  assert.equal((await call(wait, null, deviceKey)).status, 401);
  assert.equal((await call(wait + "?timeout=61", null, waitToken)).status, 400);
  const pull = (suffix = "") => call("/api/v1/events/pull" + suffix, null, waitToken);
  assert.equal((await call("/api/v1/events/pull", null, deviceKey)).status, 401);
  assert.equal((await pull("?since=-1")).status, 400);
  assert.deepEqual(await (await pull()).json(), { status: "empty" });
  const watch = () => call(wait + "?timeout=3", null, waitToken);
  const pending = watch();
  await new Promise(r => setTimeout(r, 100));
  assert.equal((await watch()).status, 409);
  const message = { deviceKey, title: "Drel", body: "构建完成" };
  reject = true;
  assert.equal((await call("/push", message)).status, 429);
  assert.equal((await watch()).status, 409);
  assert.deepEqual(await (await pull()).json(), { status: "empty" });
  reject = false;
  assert.equal((await call("/push", message)).status, 200);
  assert.deepEqual(await (await pending).json(), { status: "accepted" });
  const event = await (await pull()).json();
  assert.ok(Number.isSafeInteger(event.acceptedAt));
  assert.deepEqual(event, { status: "accepted", acceptedAt: event.acceptedAt });
  assert.deepEqual(await (await pull("?since=" + event.acceptedAt)).json(), { status: "empty" });
  for (let i = 0; i < 31; i++) assert.deepEqual(await (await pull()).json(), event);
  const decoded = decrypt(sent);
  assert.equal(decoded.body, message.body);
  assert.equal(decoded.drelSourceChannel, "drel.selfhosted." + origin);
  const original = sent;
  assert.equal((await call("/push", { deviceKey, drelEnvelope: original })).status, 200);
  assert.equal(sent, original);
  assert.equal((await call("/push", { ...message, body: "x".repeat(3000) })).status, 413);
  assert.equal((await call("/push", { deviceKey, drelEnvelope: "bad" })).status, 400);
  assert.equal((await call("/" + deviceKey, { body: "private" })).status, 200);
  assert.equal(decrypt(sent).body, "private");
  assert.equal((await get("/" + deviceKey + "/Drel/hello%20world")).status, 200);
  assert.equal(decrypt(sent).body, "hello world");
  const start = Date.now();
  const timeout = await call(wait + (process.env.FULL_WAIT ? "" : "?timeout=1"), null, waitToken);
  assert.deepEqual(await timeout.json(), { status: "timeout" });
  assert.ok(Date.now() - start >= (process.env.FULL_WAIT ? 59900 : 900));
  const revoked = watch();
  await new Promise(r => setTimeout(r, 100));
  assert.equal((await call("/unregister", { key: deviceKey, deviceToken })).status, 200);
  assert.equal((await revoked).status, 410);
  assert.equal((await checkPair()).status, 410);
  assert.equal((await pull()).status, 401);
  assert.equal((await watch()).status, 401);
  assert.equal((await call("/push", message)).status, 404);
});

test("replacement invalidates a ticket and a relay redirect fails closed", async t => {
  const calls = [];
  const call = setup(t, async req => {
    calls.push(req.url);
    return Response.redirect("https://example.org/", 307);
  });
  const pair = () => call("/self-hosted/pairings", null, secret).then(r => r.json());
  const stale = await pair();
  const current = await pair();
  const register = pairingToken => call("/self-hosted/register",
    { deviceKey, deviceToken, encryptionPublicKey, pairingToken });
  assert.equal((await register(stale.pairingToken)).status, 401);
  assert.equal((await register(current.pairingToken)).status, 502);
  assert.equal((await register(current.pairingToken)).status, 401);
  assert.equal((await call("/push", { deviceKey, body: "test" })).status, 404);
  assert.deepEqual(calls, ["https://api.drel.app/managed-push/pairings"]);
});
