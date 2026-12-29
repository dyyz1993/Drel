import assert from "node:assert/strict";
import { test } from "node:test";
import { createHash, verify, createDecipheriv, createPublicKey, diffieHellman, generateKeyPairSync, hkdfSync } from "node:crypto";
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
    modules: [cfg.main, "src/envelope.js", "src/pair.js", "src/apps.js", "src/mcp.js", "src/sample.js"].map(path => ({ type: "ESModule", path })), compatibilityDate: cfg.compatibility_date,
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

test("one pairing publishes, verifies, installs, updates and revokes a private offline bundle", async t => {
  const notifications = [];
  let failDelivery = false;
  const call = setup(t, async request => {
    assert.equal(new URL(request.url).origin, "https://api.drel.app");
    const text = await request.text();
    assert.doesNotMatch(text, /index.html|demo.js|private\.|publishToken|catalog|离线/);
    const body = text && JSON.parse(text);
    if (request.url.endsWith("/pairings")) return Response.json({ pairingToken: crypto.randomUUID() });
    if (request.url.endsWith("/register")) return Response.json({
      schema: "drel.managed-encrypted-push-registration.v1", deviceKey: body.deviceKey
    });
    if (request.url.endsWith("/unregister")) return Response.json({ removed: true });
    assert.deepEqual(Object.keys(body), ["drelEnvelope"]);
    notifications.push(decrypt(body.drelEnvelope));
    return Response.json({ code: 200 }, { status: failDelivery ? 503 : 200 });
  });
  const get = (path, token) => call(path, undefined, token, "GET");
  const mcp = (token, method, params) => call("/mcp", { jsonrpc: "2.0", id: 1, method, params }, token);
  const gateway = "/api/v1/gateway";
  const descriptor = await (await get(gateway)).json();
  const catalog = async path => (await (await get(path)).json()).manifests;
  const pair = async key => {
    const ticket = await (await call("/self-hosted/pairings", null, secret)).json();
    const qr = new URL(ticket.configurationURL);
    assert.equal(qr.searchParams.get("gatewayKey"), descriptor.publicKey);
    assert.ok(!qr.href.includes(ticket.publishToken));
    const scoped = await (await get(gateway, ticket.pairingToken)).json();
    assert.equal(scoped.publicKey, descriptor.publicKey);
    assert.ok(!qr.href.includes(scoped.manifestPath.split("=")[1]));
    assert.deepEqual(await catalog(scoped.manifestPath), []);
    assert.equal((await mcp(ticket.publishToken, "tools/list")).status, 401);
    assert.equal((await call("/self-hosted/register", {
      deviceToken, deviceKey: key, encryptionPublicKey, pairingToken: ticket.pairingToken
    })).status, 200);
    assert.equal((await get(gateway, ticket.pairingToken)).status, 401);
    return { ...ticket, path: scoped.manifestPath };
  };
  const first = await pair(deviceKey);
  for (const wrong of [first.waitToken, first.pairingToken, secret, deviceKey, undefined]) {
    assert.equal((await mcp(wrong, "tools/list")).status, 401);
  }
  const rpc = async (method, params) => {
    const r = await mcp(first.publishToken, method, params);
    assert.equal(r.status, 200);
    const body = await r.json();
    assert.equal(body.id, 1);
    return body.result;
  };
  assert.equal((await rpc("initialize", { protocolVersion: "2025-06-18" })).protocolVersion, "2025-06-18");
  assert.deepEqual((await rpc("tools/list")).tools.map(x => x.name), ["list_apps", "publish_offline_app"]);
  const publish = args => rpc("tools/call", { name: "publish_offline_app", arguments: args });
  const files = [
    { path: "index.html", content: '<!doctype html><title>离线</title><script src="js/demo.js"></script>' },
    { path: "js/demo.js", content: 'document.body.textContent="离线就绪";' },
    { path: "icon.png", content: "AP8=", encoding: "base64" }
  ];
  const input = { slug: "demo", name: "私人 Demo", version: 1, files };
  for (const bad of [
    { files: [] }, { slug: "dev.drel.app" }, { version: 0 }, { capabilities: ["camera"] },
    { files: [{ path: "index.html", content: "x".repeat(1048577) }] },
    ...["../a.js", "INDEX.html", "index.html/b.js", "a%2fb.css", "app.exe", "/app.css"]
      .map(path => ({ files: [...files, { path, content: "x" }] }))
  ]) assert.equal((await publish({ ...input, ...bad })).isError, true);
  assert.equal(notifications.length, 0);
  const result = (await publish(input)).structuredContent;
  assert.equal(result.notification, "accepted");
  assert.equal(notifications[0].appId, result.appId);
  assert.deepEqual(await catalog(descriptor.manifestPath), []);
  const [signed] = await catalog(first.path);
  assert.equal(notifications[0].route, new URL(signed.startURL).pathname);
  assert.deepEqual(signed.routes, [notifications[0].route]);
  const { signature, ...unsigned } = signed;
  const sorted = value => Array.isArray(value) ? value.map(sorted) :
    value !== null && typeof value === "object"
      ? Object.fromEntries(Object.keys(value).sort().map(k => [k, sorted(value[k])])) : value;
  const publicKey = createPublicKey({ format: "jwk", key: { kty: "OKP", crv: "Ed25519", x: descriptor.publicKey } });
  const valid = payload => verify(null, Buffer.from(JSON.stringify(sorted(payload))), publicKey, Buffer.from(signature.value, "base64url"));
  assert.ok(valid(unsigned));
  assert.ok(!valid({ ...unsigned, name: "tampered" }));
  assert.equal(signature.keyId, descriptor.publicKeyID);
  assert.equal(signed.startURL.startsWith(origin + "/bundles/"), true);
  assert.deepEqual(signed.capabilities_v2, []);
  const download = async (url, expected) => {
    assert.equal(new URL(url).origin, origin);
    const r = await get(new URL(url).pathname);
    assert.equal(r.status, 200);
    assert.match(r.headers.get("content-security-policy"), /^sandbox /);
    const bytes = Buffer.from(await r.arrayBuffer());
    assert.equal(createHash("sha256").update(bytes).digest("hex"), expected);
    return bytes;
  };
  const pkg = JSON.parse(await download(signed.cache.resourceManifestURL, signed.cache.resourceManifestSHA256));
  assert.equal(pkg.appId, result.appId);
  assert.equal(pkg.entrypoint, "index.html");
  assert.equal(pkg.files.length, files.length);
  for (const file of pkg.files) {
    const original = files.find(f => f.path === file.path);
    const bytes = await download(file.url, file.sha256);
    assert.equal(bytes.length, file.size);
    assert.deepEqual(bytes, Buffer.from(original.content, original.encoding));
  }
  const other = await pair(crypto.randomUUID());
  assert.deepEqual(await catalog(other.path), []);
  assert.deepEqual((await (await mcp(other.publishToken, "tools/call", { name: "list_apps" })).json()).result.structuredContent.apps, []);
  assert.ok((await publish({ ...input, name: "Changed" })).isError);
  assert.deepEqual(await catalog(first.path), [signed]);
  failDelivery = true;
  const update = { ...input, version: 2 };
  assert.equal((await publish(update)).structuredContent.notification, "failed");
  const [latest] = await catalog(first.path);
  assert.equal(latest.cache.version, "2");
  assert.equal((await get(new URL(signed.startURL).pathname)).status, 404);
  failDelivery = false;
  assert.equal((await publish(update)).structuredContent.notification, "accepted");
  assert.deepEqual(await catalog(first.path), [latest]);
  assert.ok((await publish(input)).isError);
  const renewed = await pair(deviceKey);
  assert.deepEqual(await catalog(renewed.path), [latest]);
  assert.equal((await get(first.path)).status, 401);
  assert.equal((await mcp(first.publishToken, "tools/list")).status, 401);
  assert.equal((await call("/unregister", { key: deviceKey, deviceToken })).status, 200);
  assert.equal((await mcp(renewed.publishToken, "tools/list")).status, 401);
  assert.equal((await get(renewed.path)).status, 401);
  assert.equal((await get(new URL(latest.startURL).pathname)).status, 404);
});

test("paired sample uses the publisher, retries a failed notification and preserves a later release", async t => {
  let sent = 0;
  const call = setup(t, async request => {
    const text = await request.text();
    assert.doesNotMatch(text, /drel-trail|出发清单|index.html/);
    if (request.url.endsWith("/pairings")) return Response.json({ pairingToken: crypto.randomUUID() });
    if (request.url.endsWith("/register")) return Response.json({
      schema: "drel.managed-encrypted-push-registration.v1", deviceKey: JSON.parse(text).deviceKey
    });
    assert.match(request.url, /\/deliveries\//);
    assert.equal(decrypt(JSON.parse(text).drelEnvelope).title, "出发清单");
    return Response.json({ code: 200 }, { status: ++sent === 1 ? 503 : 200 });
  });
  const path = "/self-hosted/sample";
  const ticket = await (await call("/self-hosted/pairings", null, secret)).json();
  const { publishToken, waitToken, pairingToken } = ticket;
  const sample = () => call(path, null, publishToken);
  assert.equal((await sample()).status, 401);
  const gateway = await (await call("/api/v1/gateway", null, pairingToken, "GET")).json();
  const catalog = async () => (await (await call(gateway.manifestPath, null, null, "GET")).json()).manifests;
  assert.equal((await call("/self-hosted/register", { deviceToken, deviceKey, encryptionPublicKey, pairingToken })).status, 200);
  for (const wrong of [waitToken, pairingToken, secret, undefined]) {
    assert.equal((await call(path, null, wrong)).status, 401);
  }
  assert.equal((await call(path, null, publishToken, "GET")).status, 404);
  assert.equal((await call(path, { files: [] }, publishToken)).status, 400);
  assert.equal(sent, 0);
  assert.equal((await (await sample()).json()).result.structuredContent.notification, "failed");
  const [app] = await catalog();
  assert.deepEqual(app.capabilities_v2, []);
  assert.equal(app.cache.version, "1");
  const body = await (await call(new URL(app.startURL).pathname, null, null, "GET")).text();
  assert.match(body, /出发清单/);
  assert.doesNotMatch(body, /https?:|fetch\(|localStorage|BarkBridge/);
  assert.equal((await (await sample()).json()).result.structuredContent.notification, "accepted");
  assert.deepEqual(await catalog(), [app]);
  const update = await call("/mcp", { jsonrpc: "2.0", id: 2, method: "tools/call", params: {
    name: "publish_offline_app", arguments: { slug: "drel-trail", version: 2, name: "出发清单",
      files: [{ path: "index.html", content: "custom" }] }
  } }, publishToken);
  assert.equal((await update.json()).result.structuredContent.version, "2");
  assert.equal((await (await sample()).json()).result.isError, true);
  assert.equal((await catalog())[0].cache.version, "2");
  assert.equal(sent, 3);
});
