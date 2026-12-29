import { digest, encode, isEnvelope, schema, seal } from "./envelope.js";
import { pairingPage } from "./pair.js";

const keyPattern = /^[A-Za-z0-9_-]{20,128}$/;
// The stock iOS client advertises /<deviceKey> as its direct address.
const directPath = /^\/(?:push\/)?([\w-]{20,128})(?:\/([^/]+)(?:\/([^/]+))?)?$/;
const token = () => encode(crypto.getRandomValues(new Uint8Array(32)));
const reply = (body, status = 200) => Response.json(body, {
  status, headers: { "cache-control": "no-store" }
});
const fail = (status, message) => reply({ code: status, message }, status);
const unauthorized = () => fail(401, "Invalid or expired credential");
const notFound = () => fail(404, "Not found");

async function managed(path, body) {
  // Never follow redirects carrying a device token or a delivery capability.
  const response = await fetch("https://api.drel.app/managed-push/" + path, {
    method: "POST", redirect: "manual", signal: AbortSignal.timeout(10000),
    ...(body && { headers: { "content-type": "application/json" }, body: JSON.stringify(body) })
  });
  if (!response.ok) {
    await response.body?.cancel();
    throw fail([400, 413, 429, 503].includes(response.status) ? response.status : 502,
      "Official encrypted relay rejected request");
  }
  return response.json();
}

async function readBody(request) {
  if (!/^application\/json(?:;|$)/i.test(request.headers.get("content-type") || "")) {
    throw fail(415, "Expected application/json");
  }
  let size = 0;
  const decoder = new TextDecoder();
  let text = "";
  if (request.body) {
    for await (const chunk of request.body) {
      size += chunk.byteLength;
      if (size > 8192) throw fail(413, "Request too large");
      text += decoder.decode(chunk, { stream: true });
    }
  }
  try {
    const body = JSON.parse(text + decoder.decode());
    if (body && typeof body === "object" && !Array.isArray(body)) return body;
  } catch { /* Malformed JSON */ }
  throw fail(400, "Invalid JSON object");
}

export default {
  async fetch(request, env) {
    const { pathname, origin } = new URL(request.url);
    const get = request.method === "GET";
    if (get && (pathname === "/" || pathname === "/self-hosted/pair")) return pairingPage();
    if (typeof env.PAIRING_SECRET !== "string" || !/^[\w-]{32,128}$/.test(env.PAIRING_SECRET)) {
      return fail(503, "Set a random PAIRING_SECRET (32-128 URL-safe characters)");
    }
    if (get && pathname === "/health") return reply({ status: "ok", relay: "managed-encrypted" });
    if (get && pathname === "/.well-known/drel-push.json") {
      return reply({
        schema: "drel.self-hosted-push.v1", name: "Drel Private · 官方加密转发",
        publicBaseURL: origin, healthPath: "/health", pairingPath: "/self-hosted/pairings",
        requiresPairingToken: true, pairingPagePath: "/self-hosted/pair", registrationPath: "/self-hosted/register",
        recipientPath: "/self-hosted/recipients/{deviceKey}", pushPath: "/push",
        unregisterPath: "/unregister", envelopeSchema: schema, deliveryModes: ["direct", "encrypted"],
        pullPath: "/api/v1/events/pull", waitPath: "/api/v1/events/wait",
        relay: "https://api.drel.app/managed-push"
      });
    }
    if (pathname === "/self-hosted/pairings") {
      const auth = request.headers.get("authorization") ?? "";
      const actual = new TextEncoder().encode(auth);
      const expected = new TextEncoder().encode("Bearer " + env.PAIRING_SECRET);
      if (actual.length !== expected.length || !crypto.subtle.timingSafeEqual(actual, expected)) {
        return unauthorized();
      }
    }
    const direct = directPath.exec(pathname);
    const allowed = get
      ? pathname.startsWith("/self-hosted/recipients/") || direct
      : request.method === "POST" && ((direct && !direct[2]) ||
        ["/self-hosted/pairings", "/self-hosted/pairing-status", "/self-hosted/register", "/unregister", "/push",
          "/api/v1/events/pull", "/api/v1/events/wait"].includes(pathname));
    if (!allowed) return notFound();
    try {
      return await env.GATEWAY.getByName("private-v1").fetch(request);
    } catch {
      return fail(503, "Gateway temporarily unavailable");
    }
  }
};

// One SQLite-backed object per installation. Short synchronous KV operations
// consume tickets atomically. No database polling or per-request alarms.
export class PrivateGateway {
  constructor(state) {
    this.db = state.storage.kv;
    this.waiters = new Map();
    this.changing = new Set();
    this.registering = new Set();
  }

  async fetch(request) {
    try {
      const url = new URL(request.url);
      switch (url.pathname) {
        case "/self-hosted/pairings": return await this.pair(url.origin);
        case "/self-hosted/pairing-status":
        case "/api/v1/events/pull":
        case "/api/v1/events/wait": return await this.events(request, url);
        case "/self-hosted/register": return await this.change(await readBody(request), true, url.origin);
        case "/unregister": return await this.change(await readBody(request), false, url.origin);
        case "/push": return await this.push(await readBody(request), url.origin);
        default: {
          const direct = directPath.exec(url.pathname);
          if (!direct) return await this.recipient(url.pathname);
          const [, deviceKey, first, second] = direct;
          if (request.method === "POST") {
            return await this.push({ ...await readBody(request), deviceKey }, url.origin);
          }
          if (!first) {
            await this.device(deviceKey);
            return reply({ pushPath: "/push", method: "POST", contentType: "application/json" });
          }
          if (url.pathname.length > 8192) return fail(413, "Path too long");
          let title, body;
          try {
            title = second ? decodeURIComponent(first) : "";
            body = decodeURIComponent(second ?? first);
          } catch { return fail(400, "Invalid URL encoding"); }
          return await this.push({ deviceKey, title, body }, url.origin);
        }
      }
    } catch (error) {
      return error instanceof Response ? error : fail(502, "Encrypted relay unavailable");
    }
  }

  async pair(origin) {
    const pairingToken = token();
    const waitToken = token();
    const expires = Date.now() + 600000;
    this.db.put("ticket", {
      origin, expires, hash: await digest(pairingToken), watcher: await digest(waitToken)
    });
    return reply({
      pairingToken, waitToken, expiresAt: new Date(expires).toISOString(),
      configurationURL: "drel://self-hosted-push?server=" + encodeURIComponent(origin) + "&token=" + pairingToken
    });
  }

  async change(input, register, origin) {
    const { deviceToken, encryptionPublicKey, pairingToken } = input;
    const key = register ? input.deviceKey : input.key;
    if (typeof key !== "string" || !keyPattern.test(key) ||
        typeof deviceToken !== "string" || !/^[a-fA-F0-9]{32,512}$/.test(deviceToken)) {
      return fail(400, "Invalid device");
    }
    const id = "device:" + await digest(key);
    const deviceHash = await digest(deviceToken);
    const ticketHash = register && typeof pairingToken === "string" && await digest(pairingToken);
    if (this.changing.has(id)) return fail(409, "Registration in progress");
    this.changing.add(id);
    let registeringWatcher;
    try {
      const current = this.db.get(id);
      if (!register) {
        if (!current) return reply({ code: 200, removed: false });
        if (current.deviceHash !== deviceHash) return unauthorized();
        const result = await managed("unregister", { deviceKey: current.alias, deviceToken });
        if (result.removed !== true) throw fail(409, "Relay did not confirm revocation");
        this.forget(current.watcher);
        this.db.delete(id);
        return reply({ code: 200, removed: true });
      }
      const ticket = this.db.get("ticket");
      if (!ticket || ticket.hash !== ticketHash || ticket.origin !== origin ||
          ticket.expires <= Date.now()) return unauthorized();
      if (typeof encryptionPublicKey !== "string" || !/^[\w-]{43}$/.test(encryptionPublicKey)) {
        return fail(400, "Invalid X25519 key");
      }
      registeringWatcher = ticket.watcher;
      this.registering.add(registeringWatcher);
      this.db.delete("ticket");
      // Official managed registration is scoped to this gateway/device. Never
      // send the private device key, watch token or pairing secret upstream.
      const alias = current?.alias ?? token();
      const pairing = await managed("pairings");
      const result = await managed("register", {
        pairingToken: pairing.pairingToken, deviceToken, deviceKey: alias, encryptionPublicKey
      });
      if (result.deviceKey !== alias || result.schema !== "drel.managed-encrypted-push-registration.v1") {
        throw fail(502, "Unexpected registration response");
      }
      if (current) this.forget(current.watcher);
      this.db.put(id, { deviceHash, alias, encryptionPublicKey, watcher: ticket.watcher });
      this.db.put("watch:" + ticket.watcher, true);
      return reply({ schema: "drel.self-hosted-registration.v1", deviceKey: key,
        pushURL: origin + "/" + key, message: "Private gateway registered for encrypted relay" });
    } finally {
      this.registering.delete(registeringWatcher);
      this.changing.delete(id);
    }
  }

  forget(watcher) {
    this.db.delete("watch:" + watcher);
    this.waiters.get(watcher)?.(fail(410, "Pairing revoked"));
  }

  async device(key) {
    if (typeof key !== "string" || !keyPattern.test(key)) throw notFound();
    const device = this.db.get("device:" + await digest(key));
    if (!device) throw notFound();
    return device;
  }

  async recipient(path) {
    const deviceKey = path.slice("/self-hosted/recipients/".length);
    const device = await this.device(deviceKey);
    return reply({ schema: "drel.self-hosted-recipient.v1", deviceKey,
      encryptionPublicKey: device.encryptionPublicKey, pushPath: "/push", envelopeSchema: schema });
  }

  async push(input, origin) {
    const device = await this.device(input.deviceKey);
    let envelope = input.drelEnvelope;
    if (envelope !== undefined && (input.title || input.body ||
        Object.keys(input).some(k => !["deviceKey", "title", "body", "drelEnvelope"].includes(k)))) {
      return fail(400, "Do not mix plaintext with an envelope");
    }
    if (envelope === undefined) {
      const { title = "", body = "", url } = input;
      if (typeof title !== "string" || typeof body !== "string" || (!title && !body) ||
          (url !== undefined && typeof url !== "string") ||
          Object.keys(input).some(k => !["deviceKey", "title", "body", "url"].includes(k))) {
        return fail(400, "Expected title, body or encrypted envelope");
      }
      envelope = await seal(device.encryptionPublicKey, {
        title, body, url, drelSourceChannel: "drel.selfhosted." + origin
      });
    }
    if (typeof envelope === "string" && envelope.length > 3200) return fail(413, "Envelope too large");
    if (!isEnvelope(envelope)) return fail(400, "Invalid envelope");
    const result = await managed("deliveries/" + device.alias, { drelEnvelope: envelope });
    if (result.code !== 200) throw fail(502, "Delivery not confirmed");
    // A concurrent revoke or re-pair must not resurrect the old capability.
    const watchKey = "watch:" + device.watcher;
    if (this.db.get(watchKey)) {
      this.db.put(watchKey, { acceptedAt: Date.now() });
      this.waiters.get(device.watcher)?.(reply({ status: "accepted" }));
    }
    return reply({ code: 200, message: "Accepted by APNs" });
  }

  async events(request, url) {
    const auth = /^Bearer ([\w-]{43})$/.exec(request.headers.get("authorization") ?? "");
    if (!auth) return unauthorized();
    const watcher = await digest(auth[1]);
    const record = this.db.get("watch:" + watcher);
    if (url.pathname === "/self-hosted/pairing-status") {
      if (record) return reply({ status: "paired" });
      const ticket = this.db.get("ticket");
      if (this.registering.has(watcher) ||
          (ticket?.watcher === watcher && ticket.expires > Date.now())) {
        return reply({ status: "pending" });
      }
      return fail(410, "Pairing expired or replaced");
    }
    if (!record) return unauthorized();
    if (url.pathname === "/api/v1/events/pull") {
      const since = Number(url.searchParams.get("since") ?? 0);
      if (!Number.isSafeInteger(since) || since < 0) return fail(400, "Invalid since timestamp");
      // Old pairings stored true until their first confirmed delivery.
      return reply(record.acceptedAt > since
        ? { status: "accepted", acceptedAt: record.acceptedAt }
        : { status: "empty" });
    }
    const seconds = Number(url.searchParams.get("timeout") ?? 60);
    if (!Number.isInteger(seconds) || seconds < 1 || seconds > 60) return fail(400, "Timeout must be 1-60");
    if (this.waiters.has(watcher)) return fail(409, "Already waiting");
    return new Promise(resolve => {
      const finish = response => {
        clearTimeout(timer);
        request.signal.removeEventListener("abort", cancel);
        this.waiters.delete(watcher);
        resolve(response);
      };
      const cancel = () => finish(new Response(null, { status: 499 }));
      const timer = setTimeout(() => finish(reply({ status: "timeout" })), seconds * 1000);
      this.waiters.set(watcher, finish);
      request.signal.addEventListener("abort", cancel, { once: true });
      if (request.signal.aborted) cancel();
    });
  }
}
