const site = "https://drel.app";
const callback = site + "/deploy/callback";
const oauth = "https://dash.cloudflare.com/oauth2/";
const api = "https://api.cloudflare.com/client/v4";
const cookie = "__Host-drel-deploy";
const noStore = { "cache-control": "private, no-store", "referrer-policy": "no-referrer" };
const encode = bytes => btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "");
const random = () => encode(crypto.getRandomValues(new Uint8Array(32)));
const randomName = () => "drel-" + crypto.randomUUID().replaceAll("-", "").slice(0, 22);
const fail = (error, status = 400) => Response.json({ error }, { status, headers: noStore });
const session = (value, age) => cookie + "=" + value + "; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=" + age;

function configured(env) {
  return Boolean(env.DREL_CF_CLIENT_ID && env.DREL_CF_CLIENT_SECRET &&
    /^[a-z0-9_.:-]+( [a-z0-9_.:-]+)*$/i.test(env.DREL_CF_SCOPES || "") &&
    !env.DREL_CF_SCOPES.split(" ").some(x => x === "offline_access" || x === "offline"));
}

async function start(env) {
  const state = random();
  const verifier = random();
  const challenge = encode(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(verifier))));
  const query = new URLSearchParams({
    client_id: env.DREL_CF_CLIENT_ID, redirect_uri: callback, response_type: "code", scope: env.DREL_CF_SCOPES,
    state, code_challenge: challenge, code_challenge_method: "S256"
  });
  return new Response(null, { status: 303, headers: {
    ...noStore, location: oauth + "auth?" + query, "set-cookie": session([state, verifier, Date.now()].join("."), 600)
  } });
}

// "manual", never "error": the runtime accepts "error" only behind its
// fetch_redirect_error flag, and a 3xx is a failure either way — response.ok
// is false for it, and the token is never forwarded to the redirect target.
const noRedirect = "manual";

function oauthRequest(env, fields) {
  return {
    method: "POST", redirect: noRedirect, signal: AbortSignal.timeout(10000),
    headers: { authorization: "Basic " + btoa(env.DREL_CF_CLIENT_ID + ":" + env.DREL_CF_CLIENT_SECRET) },
    body: new URLSearchParams(fields)
  };
}

class ProvisionError extends Error {}

function upload(snapshot, secret, deployment) {
  const { config, modules, qr } = snapshot;
  const form = new FormData();
  form.set("metadata", JSON.stringify({
    main_module: "bootstrap.js", compatibility_date: config.compatibility_date,
    compatibility_flags: config.compatibility_flags, observability: config.observability,
    bindings: [
      { name: "PAIRING_SECRET", type: "secret_text", text: secret },
      { name: "DEPLOYMENT", type: "plain_text", text: deployment },
      ...config.durable_objects.bindings.map(item => ({
        name: item.name, type: "durable_object_namespace", class_name: item.class_name
      }))
    ],
    migrations: { new_tag: config.migrations.at(-1).tag, steps: config.migrations.map(({ tag, ...step }) => step) }
  }));
  for (const [file, text] of Object.entries(modules)) {
    form.set(file, new Blob([text], { type: "application/javascript+module" }), file);
  }
  form.set("qr-source.js", new Blob(["export default " + JSON.stringify(qr)], { type: "application/javascript+module" }), "qr-source.js");
  form.set("sequence-source.js", new Blob(["export default " + JSON.stringify(snapshot.sequence)], { type: "application/javascript+module" }), "sequence-source.js");
  return form;
}

async function provision(token, snapshot, send, progress = () => {}) {
  const request = async (path, stage, method = "GET", body) => {
    progress(stage);
    const headers = { authorization: "Bearer " + token };
    if (body && !(body instanceof FormData)) {
      headers["content-type"] = "application/json";
      body = JSON.stringify(body);
    }
    const response = await send(api + path, {
      headers, method, body, redirect: noRedirect, signal: AbortSignal.timeout(20000)
    });
    // Cloudflare does not always answer in JSON (a refusal from its edge can
    // be plain text or HTML); the status alone still says why.
    const data = await response.json().catch(() => null);
    if (!response.ok || data?.success !== true) {
      if (stage === "subdomain" && data?.errors?.[0]?.code === 10007) return null;
      throw new ProvisionError(response.status === 403 ? "permissions" : stage);
    }
    return data.result;
  };
  // Never silently pick a destination when the user granted several accounts.
  const accounts = await request("/accounts?per_page=2", "accounts");
  if (accounts?.length !== 1 || !/^[a-f0-9]{32}$/i.test(accounts[0].id)) throw new ProvisionError("accounts");
  const root = "/accounts/" + accounts[0].id + "/workers";
  const info = await request(root + "/subdomain", "subdomain");
  const { subdomain } = info ?? await request(root + "/subdomain", "register", "PUT", { subdomain: randomName() });
  if (!/^[a-z0-9][a-z0-9-]{0,61}[a-z0-9]$/.test(subdomain)) throw new ProvisionError("subdomain");
  const name = randomName();
  const path = root + "/scripts/" + name;
  const secret = random();
  const deployment = random();
  const origin = "https://" + name + "." + subdomain + ".workers.dev";
  await request(path, "upload", "PUT", upload(snapshot, secret, deployment));
  try {
    await request(path + "/subdomain", "enable", "POST", { enabled: true, previews_enabled: false });
  } catch {
    // Preserve access to the new Worker if publication needs dashboard intervention.
    return { origin, secret, deployment, error: "enable" };
  }
  return { origin, secret, deployment };
}

async function finish(request, env, snapshot, send) {
  const value = (request.headers.get("cookie") || "").split(/; */).find(c => c.startsWith(cookie + "="));
  const [state, verifier, issued] = (value?.slice(cookie.length + 1) || "").split(".");
  const elapsed = Date.now() - Number(issued);
  if (!/^[\w-]{43}$/.test(state) || !/^[\w-]{43}$/.test(verifier) || !(elapsed >= 0 && elapsed < 600000)) {
    return fail("session");
  }
  if (request.headers.get("content-type") !== "application/json" ||
      Number(request.headers.get("content-length")) > 8192) return fail("session");
  const input = await request.json().catch(() => null);
  if (input?.state !== state || typeof input.code !== "string" || !input.code || input.code.length > 4096) {
    return fail("session");
  }
  let tokens;
  let result;
  let stage = "authorization";
  try {
    const response = await send(oauth + "token", oauthRequest(env, {
      grant_type: "authorization_code", redirect_uri: callback, code: input.code, code_verifier: verifier
    }));
    if (!response.ok) throw new ProvisionError("authorization");
    tokens = await response.json();
    if (!tokens?.access_token) throw new ProvisionError("authorization");
    result = await provision(tokens.access_token, snapshot, send, name => { stage = name; });
  } catch (error) {
    // A named stage is the page's business. Anything else is a fault: say
    // where it stopped, with the error's name only — its message can quote
    // a URL, and this response reaches the browser.
    if (error instanceof ProvisionError) result = { error: error.message };
    else {
      console.error("drel deploy stopped at " + stage + ": " + (error?.name || typeof error));
      result = { error: "network", stage };
    }
  } finally {
    // Attempt revocation on both success and failure. Never log or persist grants.
    for (const type of ["refresh_token", "access_token"]) {
      if (!tokens?.[type]) continue;
      try {
        const revoked = await send(oauth + "revoke", oauthRequest(env, { token: tokens[type], token_type_hint: type }));
        if (!revoked.ok) result.revokeFailed = true;
      } catch { result.revokeFailed = true; }
    }
  }
  return Response.json(result, { status: result.error ? 502 : 200,
    headers: { ...noStore, "set-cookie": session("", 0) } });
}

export async function deploy(request, env, snapshot, pairingPage, send = fetch) {
  const url = new URL(request.url);
  if (url.pathname === "/deploy/available" && request.method === "GET") {
    return Response.json({ enabled: url.origin === site && configured(env) }, { headers: noStore });
  }
  if (url.origin !== site || !configured(env)) return fail("disabled", 404);
  if (request.method === "GET") {
    if (url.pathname === "/deploy/callback") return pairingPage();
    if (url.pathname === "/deploy/qr.js") return new Response(snapshot.qr, {
      headers: { ...noStore, "content-type": "text/javascript; charset=utf-8" }
    });
  }
  if (request.method !== "POST" || request.headers.get("origin") !== site) return fail("origin", 403);
  if (url.pathname === "/deploy/start") return start(env);
  if (url.pathname === "/deploy/finish") return finish(request, env, snapshot, send);
  return fail("missing", 404);
}
