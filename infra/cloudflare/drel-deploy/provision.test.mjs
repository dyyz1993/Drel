import assert from "node:assert/strict";
import { runInNewContext } from "node:vm";
import { test } from "node:test";
import { readFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { createRequire } from "node:module";
import { deploy } from "./provision.js";
import { callbackScript } from "./callback.js";
import { pairingPage } from "../drel-private/src/pair.js";

const snapshot = JSON.parse(readFileSync(new URL("../../../build/drel-deploy/snapshot.json", import.meta.url)));
const env = { DREL_CF_CLIENT_ID: "test", DREL_CF_CLIENT_SECRET: crypto.randomUUID(), DREL_CF_SCOPES: "test.write test.read" };
const site = "https://drel.app";
const account = "a".repeat(32);
const request = (path, options) => new Request(site + "/deploy/" + path, options);
const start = () => request("start", { method: "POST", headers: { origin: site } });
const handler = (req, send) => deploy(req, env, snapshot, () => pairingPage(callbackScript), send);
const ok = result => Response.json({ result, success: true });

async function flow({ count = 1, first = false, denied = false, deniedPlain = false, failedPlain = false, crash = false, revokeFailed = false, enableFailed = false } = {}) {
  const redirect = await handler(start());
  assert.equal(redirect.status, 303);
  const url = new URL(redirect.headers.get("location"));
  assert.equal(url.origin, "https://dash.cloudflare.com");
  assert.equal(url.searchParams.get("redirect_uri"), site + "/deploy/callback");
  assert.equal(url.searchParams.get("code_challenge_method"), "S256");
  const cookie = redirect.headers.get("set-cookie");
  assert.match(cookie, /Secure; HttpOnly; SameSite=Lax/);
  const state = url.searchParams.get("state");
  const finish = (value = state, session = cookie) => request("finish", {
    method: "POST", headers: { origin: site, "content-type": "application/json", cookie: session.split(";")[0] },
    body: JSON.stringify({ code: "synthetic", state: value })
  });
  const seen = { grants: [], writes: 0 };
  const token = crypto.randomUUID();
  async function send(path, opts) {
    assert.equal(opts.redirect, "manual");
    if (path.endsWith("/oauth2/token")) {
      assert.equal(opts.body.get("code"), "synthetic");
      const verifier = opts.body.get("code_verifier");
      assert.equal(createHash("sha256").update(verifier).digest("base64url"), url.searchParams.get("code_challenge"));
      return Response.json({ access_token: token, refresh_token: "refresh" });
    }
    if (path.endsWith("/oauth2/revoke")) {
      seen.grants.push(opts.body.get("token_type_hint"));
      return new Response(null, { status: revokeFailed ? 503 : 200 });
    }
    assert.equal(opts.headers.authorization, "Bearer " + token);
    const base = "https://api.cloudflare.com/client/v4/accounts";
    if (path === base + "?per_page=2") return ok(Array(count).fill({ id: account }));
    assert.ok(path.startsWith(base + "/" + account + "/workers/"));
    if (opts.method === "GET") {
      if (first) return Response.json({ success: false, errors: [{ code: 10007 }] }, { status: 404 });
      return ok({ subdomain: "example" });
    }
    seen.writes++;
    if (path.endsWith("/workers/subdomain")) {
      assert.equal(first, true);
      return ok(JSON.parse(opts.body));
    }
    if (path.endsWith("/subdomain")) {
      assert.deepEqual(JSON.parse(opts.body), { enabled: true, previews_enabled: false });
      return enableFailed ? new Response(null, { status: 500 }) : ok({});
    }
    assert.match(path, /\/scripts\/drel-[a-f0-9]{22}$/);
    assert.equal(opts.method, "PUT");
    seen.upload = opts.body;
    if (denied) return Response.json({ success: false }, { status: 403 });
    // Cloudflare does not always answer in JSON; the status still says why.
    if (deniedPlain) return new Response("Forbidden", { status: 403, headers: { "content-type": "text/plain" } });
    if (failedPlain) return new Response("<html>upstream error</html>", { status: 502, headers: { "content-type": "text/html" } });
    if (crash) throw new TypeError("fetch failed");
    return ok({});
  }
  const response = await handler(finish(), send);
  const raw = await response.text();
  assert.ok(!raw.includes(token) && !raw.includes(env.DREL_CF_CLIENT_SECRET));
  assert.match(response.headers.get("set-cookie"), /Max-Age=0/);
  assert.deepEqual(seen.grants, ["refresh_token", "access_token"]);
  return { result: JSON.parse(raw), seen, finish };
}

test("site origin, state, browser session and callback isolation", async () => {
  assert.equal((await deploy(start(), {}, snapshot)).status, 404);
  assert.equal((await handler(request("start", { method: "POST" }))).status, 403);
  const cb = await handler(request("callback?code=unused"));
  assert.match(cb.headers.get("content-security-policy"), /frame-ancestors 'none'/);
  const html = await cb.text();
  assert.ok(!html.includes("unused") && !html.includes("beacon.min.js"));
  // The callback page is served by drel.app, so the animated figure is the site asset.
  assert.ok(html.includes('<link rel="stylesheet" href="https://drel.app/assets/flow.css">'));
  assert.ok(html.includes('<script src="https://drel.app/assets/flow.js" nonce="'));
  for (const [, code] of html.matchAll(/<script[^>]*>([^]*?)<\/script>/g)) new Function(code);
  const { finish } = await flow();
  const unexpected = () => assert.fail("unexpected grant exchange");
  assert.equal((await handler(finish("wrong"), unexpected)).status, 400);
  assert.equal((await handler(finish(undefined, ""), unexpected)).status, 400);
});

test("the pairing page puts the QR code in its own image and link, and drops an empty figure", async () => {
  // Another block (today the animated figure) sits before the QR code in the
  // document, so a page script that takes the first img or a of the page
  // would draw the QR code somewhere else and leave the QR slot empty
  // (2026-12-31: it landed on the diagram's image and link).
  const response = pairingPage("", false);
  // The player's stylesheet is a file from the Worker; scripts stay nonce-only.
  assert.match(response.headers.get("content-security-policy"), /style-src 'unsafe-inline' 'self'; script-src 'nonce-/);
  const page = await response.text();
  const script = [...page.matchAll(/<script(?: [^>]*)?>([^]*?)<\/script>/g)].map(([, code]) => code).filter(code => code.trim()).join("\n");
  assert.ok(page.indexOf('id="flow"') < page.indexOf('id="scan"'));
  const node = () => ({ hidden: false, attrs: {}, textContent: "", value: "", disabled: false,
    setAttribute(name, value) { this.attrs[name] = value; }, removeAttribute(name) { delete this.attrs[name]; }, reset() {} });
  const nodes = new Map();
  const find = selector => { if (!nodes.has(selector)) nodes.set(selector, node()); return nodes.get(selector); };
  const decoyImg = node(), decoyLink = node(), qrImg = node(), qrLink = node();
  const scan = find("#scan");
  scan.querySelector = selector => ({ img: qrImg, a: qrLink }[selector] || find("#scan textarea"));
  find("form").querySelector = () => node();
  const removed = [];
  find("#flow").remove = () => removed.push("#flow");
  const listeners = {};
  let mounted = false;
  // What document.querySelector returns when it is given a bare tag, and for
  // the player the deferred flow.js mounts (absent until it has run).
  const document = { querySelector: selector => {
    if (selector === "img") return decoyImg;
    if (selector === "a") return decoyLink;
    if (selector === ".flow .play") return mounted ? node() : null;
    return find(selector);
  } };
  const origin = "https://drel-example.workers.dev";
  const configurationURL = "drel://self-hosted-push?server=" + origin + "&token=ticket";
  const calls = [];
  const info = find("#info");
  await runInNewContext(script + '\ncreateCode("s".repeat(43));', {
    document, URL, Date, AbortSignal, setTimeout: () => 0, addEventListener: (name, fn) => { listeners[name] = fn; },
    location: { origin, reload() {} }, navigator: {},
    qrcode: () => ({ addData() {}, make() {}, createDataURL: () => "data:image/gif;base64,QR" }),
    async fetch(path) {
      calls.push(path);
      if (path.endsWith("/self-hosted/pairings")) return { ok: true, status: 200, json: async () => ({ configurationURL, expiresAt: new Date(Date.now() + 60000).toISOString(), waitToken: "w" }) };
      return { ok: true, status: 200, json: async () => ({ status: "waiting" }) };
    }
  });
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(qrImg.src, "data:image/gif;base64,QR");
  assert.equal(qrLink.href, configurationURL);
  assert.equal(decoyImg.src, undefined);
  assert.equal(decoyLink.href, undefined);
  assert.equal(scan.hidden, false);
  // A gateway deployed without the figure files must not offer an empty
  // player; one that has them keeps it.
  listeners.load();
  assert.deepEqual(removed, ["#flow"]);
  mounted = true;
  listeners.load();
  assert.deepEqual(removed, ["#flow"]);
  assert.deepEqual(calls, [origin + "/self-hosted/pairings", origin + "/self-hosted/pairing-status"]);
  assert.match(info.textContent, /等待扫码/);
});

test("multiple accounts stop before writing, API errors revoke access and partial installs stay recoverable", async () => {
  const multiple = await flow({ count: 2 });
  assert.equal(multiple.seen.writes, 0);
  assert.equal(multiple.result.error, "accounts");
  const { result } = await flow({ denied: true, revokeFailed: true });
  assert.deepEqual(result, { error: "permissions", revokeFailed: true });
  // The live failure of 2026-12-30: the upload was refused with a body that
  // was not JSON, and the page could only say the result was unknown.
  assert.equal((await flow({ deniedPlain: true })).result.error, "permissions");
  assert.equal((await flow({ failedPlain: true })).result.error, "upload");
  // A fault that is not an answer (the connection dies) names its stage and
  // never the error's message.
  const fault = await flow({ crash: true });
  assert.deepEqual({ error: fault.result.error, stage: fault.result.stage }, { error: "network", stage: "upload" });
  const partial = await flow({ enableFailed: true });
  assert.equal(partial.result.error, "enable");
  assert.equal(partial.result.secret.length, 43);
});

test("the exact uploaded modules run in workerd and create a QR ticket for the deployed origin", async t => {
  const { result, seen } = await flow({ first: true });
  assert.equal(seen.writes, 3);
  const form = seen.upload;
  const meta = JSON.parse(form.get("metadata"));
  assert.deepEqual(meta.migrations, { new_tag: "v1", steps: [{ new_sqlite_classes: ["PrivateGateway"] }] });
  const bindings = Object.fromEntries(meta.bindings.filter(b => b.text).map(b => [b.name, b.text]));
  assert.equal(bindings.PAIRING_SECRET, result.secret);
  const modules = [];
  for (const [path, file] of form) {
    if (path !== "metadata") modules.push({ type: "ESModule", path, contents: await file.text() });
  }
  modules.sort((a,b) => Number(b.path === meta.main_module) - Number(a.path === meta.main_module));
  const { Miniflare, convertV4MiniflareOptions } = createRequire(new URL("../drel-private/package.json", import.meta.url))("miniflare");
  const mf = new Miniflare(convertV4MiniflareOptions({
    modules, compatibilityDate: meta.compatibility_date, compatibilityFlags: meta.compatibility_flags, bindings,
    durableObjects: { GATEWAY: { className: "PrivateGateway", useSQLite: true } }
  }));
  t.after(() => mf.dispose());
  const headers = { origin: site, authorization: "Bearer " + result.secret };
  const check = await mf.dispatchFetch(result.origin + "/health", { headers });
  assert.equal((await check.json()).deployment, result.deployment);
  const qr = await mf.dispatchFetch(result.origin + "/qr.js");
  assert.equal(await qr.text(), snapshot.qr);
  // The pairing page's animated figure comes from the deployed Worker itself.
  for (const [path, type, text] of [["/flow.js", "text/javascript; charset=utf-8", snapshot.flow.js], ["/flow.css", "text/css; charset=utf-8", snapshot.flow.css]]) {
    const asset = await mf.dispatchFetch(result.origin + path);
    assert.equal(asset.headers.get("content-type"), type);
    assert.equal(await asset.text(), text);
  }
  const other = await mf.dispatchFetch(result.origin + "/health", { headers: { origin: "https://example.com" } });
  assert.equal(other.headers.get("access-control-allow-origin"), null);
  for (const [path, origin, expected] of [
    ["/self-hosted/sample", site, site], ["/self-hosted/sample", "https://example.com", null], ["/mcp", site, null]
  ]) {
    const preflight = await mf.dispatchFetch(result.origin + path, { method: "OPTIONS", headers: { origin } });
    assert.equal(preflight.headers.get("access-control-allow-origin"), expected);
  }
  const ticket = await mf.dispatchFetch(result.origin + "/self-hosted/pairings", { method: "POST", headers });
  assert.equal(ticket.headers.get("access-control-allow-origin"), site);
  assert.equal(new URL((await ticket.json()).configurationURL).searchParams.get("server"), result.origin);
  // The Worker's own pairing page shows the figure from its own copy: after
  // the form, before the QR code, loaded from the Worker with the page's nonce.
  const page = await (await mf.dispatchFetch(result.origin + "/self-hosted/pair")).text();
  assert.ok(page.includes('<link rel="stylesheet" href="/flow.css">'));
  assert.match(page, /<script src="\/flow\.js" nonce="[0-9a-f-]{36}" defer><\/script>/);
  assert.ok(page.includes('<details id="flow"><summary>数据怎么流</summary><div class="flow" data-flow></div></details>'));
  assert.ok(!page.includes("drel.app/assets"));
  assert.ok(page.indexOf("</form>") < page.indexOf('id="flow"') && page.indexOf('id="flow"') < page.indexOf('id="scan"'));
});

test("the callback retries the original Worker, verifying its deployment before passing the secret", async () => {
  const { result } = await flow({ enableFailed: true });
  const nodes = new Map();
  const find = selector => {
    if (!nodes.has(selector)) nodes.set(selector, { hidden: true });
    return nodes.get(selector);
  };
  const retry = find("#retry");
  const calls = [];
  let verified = false;
  let codes = 0;
  await runInNewContext(callbackScript, {
    URLSearchParams, AbortSignal, location: { search: "?code=synthetic&state=test" },
    history: { replaceState: () => {} }, setTimeout: resolve => resolve(),
    info: find("#info"), find, retry, base: "",
    async fetch(path, options) {
      calls.push({ path, options });
      if (path === "/deploy/finish") return Response.json(result, { status: 502 });
      return Response.json({ status: "ok", deployment: verified ? result.deployment : "another-worker" });
    },
    async createCode(secret) {
      codes++;
      assert.equal(secret, result.secret);
    }
  });
  assert.equal(retry.hidden, false);
  await retry.onclick();
  assert.equal(codes, 0);
  assert.equal(retry.hidden, false);
  verified = true;
  await retry.onclick();
  assert.equal(codes, 1);
  assert.equal(retry.hidden, true);
  assert.equal(calls[0].path, "/deploy/finish");
  for (const { path, options } of calls.slice(1)) {
    assert.equal(path, result.origin + "/health");
    assert.equal(options.credentials, "omit");
    assert.equal(options.redirect, "error");
    assert.ok(!JSON.stringify(options).includes(result.secret));
  }
});

test("the deploy route itself runs in workerd with the production runtime settings", async t => {
  // The uploaded modules were always exercised in workerd; this route was
  // only ever run under Node. On 2026-12-30 it failed live at its first
  // fetch — redirect: "error" needs a compatibility flag the Pages project
  // did not have — while passing under Node. It runs here with the
  // production compatibility date and no flags, against a stand-in for
  // Cloudflare's OAuth and API endpoints.
  const source = readFileSync(new URL("./provision.js", import.meta.url), "utf8");
  const entry = 'import { deploy } from "./provision.js";\n' +
    "const snapshot = " + JSON.stringify(snapshot) + ";\n" +
    'export default { fetch: (request, env) => deploy(request, env, snapshot, () => new Response("pairing page")) };\n';
  const { Miniflare, convertV4MiniflareOptions } = createRequire(new URL("../drel-private/package.json", import.meta.url))("miniflare");
  const token = crypto.randomUUID();
  const seen = [];
  const cloudflare = async request => {
    const url = new URL(request.url);
    // Drain every body: one left unread keeps the proxy's stream open, and
    // the request after it never completes.
    await request.arrayBuffer();
    seen.push(request.method + " " + url.pathname);
    if (url.pathname === "/oauth2/token") return Response.json({ access_token: token, refresh_token: "refresh" });
    if (url.pathname === "/oauth2/revoke") return new Response(null, { status: 200 });
    assert.equal(request.headers.get("authorization"), "Bearer " + token);
    if (url.pathname === "/client/v4/accounts") return ok([{ id: account }]);
    if (url.pathname.endsWith("/workers/subdomain")) return ok({ subdomain: "example" });
    return ok({});
  };
  const mf = new Miniflare(convertV4MiniflareOptions({
    modules: [
      { type: "ESModule", path: "index.js", contents: entry },
      { type: "ESModule", path: "provision.js", contents: source }
    ],
    compatibilityDate: "2026-08-25", bindings: env, outboundService: cloudflare
  }));
  t.after(() => mf.dispose());
  const redirect = await mf.dispatchFetch(site + "/deploy/start", { method: "POST", redirect: "manual", headers: { origin: site } });
  assert.equal(redirect.status, 303);
  const cookie = redirect.headers.get("set-cookie")?.split(";")[0];
  const state = new URL(redirect.headers.get("location")).searchParams.get("state");
  const response = await mf.dispatchFetch(site + "/deploy/finish", {
    method: "POST", redirect: "manual",
    headers: { origin: site, "content-type": "application/json", cookie },
    body: JSON.stringify({ code: "synthetic", state })
  });
  const result = await response.json();
  assert.equal(response.status, 200, JSON.stringify(result) + " — " + seen.join(", "));
  assert.match(result.origin, /^https:\/\/drel-[a-f0-9]{22}\.example\.workers\.dev$/);
  const script = "/client/v4/accounts/" + account + "/workers/scripts/" + result.origin.slice(8, 35);
  assert.ok(seen.includes("PUT " + script) && seen.includes("POST " + script + "/subdomain"), seen.join(", "));
});
