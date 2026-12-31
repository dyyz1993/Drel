import { digest, encode, isEnvelope, schema, seal } from "./envelope.js";
import { PrivateApps } from "./apps.js";
import { PrivateContent, contentLimits, contentSchema, prepareContent } from "./content.js";
import { handleMCP } from "./mcp.js";
import { sampleApp } from "./sample.js";
import { pairingPage } from "./pair.js";
import { deliveryFailure, envelopeMessageId, managed as viaManagedRelay, postAPNs, providerToken, tokenService } from "./apns.js";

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

async function readBody(request, limit = 8192) {
  if (!/^application\/json(?:;|$)/i.test(request.headers.get("content-type") || "")) {
    throw fail(415, "Expected application/json");
  }
  let size = 0;
  const decoder = new TextDecoder();
  let text = "";
  if (request.body) {
    for await (const chunk of request.body) {
      size += chunk.byteLength;
      if (size > limit) throw fail(413, "Request too large");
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
    // Two ways to reach Apple: through the official encrypted relay, or
    // straight from this Worker with the hourly provider token (ADR-0007).
    // The relay stays available for gateways deployed before the token.
    const viaRelay = viaManagedRelay(env);
    if (get && (pathname === "/" || pathname === "/self-hosted/pair")) return pairingPage("", viaRelay);
    if (typeof env.PAIRING_SECRET !== "string" || !/^[\w-]{32,128}$/.test(env.PAIRING_SECRET)) {
      return fail(503, "Set a random PAIRING_SECRET (32-128 URL-safe characters)");
    }
    if (get && pathname === "/health") return reply({ status: "ok", relay: viaRelay ? "managed-encrypted" : "apns-direct" });
    if (get && pathname === "/.well-known/drel-push.json") {
      return reply({
        schema: "drel.self-hosted-push.v1", name: viaRelay ? "Drel Private · 官方加密转发" : "Drel Private · APNs 直达",
        publicBaseURL: origin, healthPath: "/health", pairingPath: "/self-hosted/pairings",
        requiresPairingToken: true, pairingPagePath: "/self-hosted/pair", registrationPath: "/self-hosted/register",
        recipientPath: "/self-hosted/recipients/{deviceKey}", pushPath: "/push",
        unregisterPath: "/unregister", envelopeSchema: schema, deliveryModes: ["direct", "encrypted"],
        delivery: viaRelay ? "managed-encrypted" : "apns-direct",
        gatewayPath: "/api/v1/gateway", mcpPath: "/mcp",
        pullPath: "/api/v1/events/pull", waitPath: "/api/v1/events/wait",
        contentPath: "/api/v1/content/{id}", contentMaxBytes: contentLimits(env).maxBytes,
        relay: viaRelay ? "https://api.drel.app/managed-push" : tokenService(env)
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
    if (pathname === "/mcp") {
      if (request.method !== "POST") return new Response(null, { status: 405, headers: { allow: "POST" } });
      if (request.headers.has("origin") && request.headers.get("origin") !== origin) return fail(403, "Invalid origin");
    }
    const direct = directPath.exec(pathname);
    const allowed = get
      ? pathname.startsWith("/self-hosted/recipients/") || direct || pathname.startsWith("/bundles/") ||
        pathname === "/api/v1/gateway" || pathname === "/api/v1/html-apps" || pathname.startsWith("/api/v1/content/")
      : request.method === "POST" && ((direct && !direct[2]) ||
        ["/self-hosted/pairings", "/self-hosted/pairing-status", "/self-hosted/register", "/unregister", "/push",
          "/self-hosted/content", "/api/v1/events/pull", "/api/v1/events/wait", "/mcp", "/self-hosted/sample"].includes(pathname));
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
  constructor(state, env) {
    this.db = state.storage.kv;
    this.env = env;
    this.apps = new PrivateApps(state);
    this.content = new PrivateContent(state);
    this.waiters = new Map();
    this.changing = new Set();
    this.registering = new Set();
  }

  async fetch(request) {
    try {
      const url = new URL(request.url);
      if (url.pathname.startsWith("/bundles/")) return this.apps.resource(url.pathname);
      if (url.pathname.startsWith("/api/v1/content/")) return await this.contentFetch(url);
      switch (url.pathname) {
        case "/api/v1/gateway": return await this.gateway(request, url.origin);
        case "/api/v1/html-apps": return await this.catalog(url);
        case "/self-hosted/content": return await this.push({ ...await readBody(request, this.bodyLimit()), contentOnly: true }, url.origin);
        case "/self-hosted/sample": return await this.mcp(request, url.origin, {
          jsonrpc: "2.0", id: 1, method: "tools/call",
          params: { name: "publish_offline_app", arguments: sampleApp }
        });
        case "/mcp": return await this.mcp(request, url.origin);
        case "/self-hosted/pairings": return await this.pair(url.origin);
        case "/self-hosted/pairing-status":
        case "/api/v1/events/pull":
        case "/api/v1/events/wait": return await this.events(request, url);
        case "/self-hosted/register": return await this.change(await readBody(request), true, url.origin);
        case "/unregister": return await this.change(await readBody(request), false, url.origin);
        case "/push": return await this.push(await readBody(request, this.bodyLimit()), url.origin);
        default: {
          const direct = directPath.exec(url.pathname);
          if (!direct) return await this.recipient(url.pathname);
          const [, deviceKey, first, second] = direct;
          if (request.method === "POST") {
            return await this.push({ ...await readBody(request, this.bodyLimit()), deviceKey }, url.origin);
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
    const publishToken = token();
    const gateway = await this.apps.gateway(origin);
    const expires = Date.now() + 600000;
    this.db.put("ticket", {
      origin, expires, hash: await digest(pairingToken), watcher: await digest(waitToken),
      publisher: await digest(publishToken), reader: token()
    });
    return reply({
      pairingToken, waitToken, publishToken, expiresAt: new Date(expires).toISOString(),
      configurationURL: "drel://self-hosted-push?server=" + encodeURIComponent(origin) + "&token=" + pairingToken +
        "&gatewayKey=" + gateway.publicKey
    });
  }

  async gateway(request, origin) {
    if (!request.headers.has("authorization")) return reply(await this.apps.gateway(origin));
    const bearer = /^Bearer ([\w-]{43})$/.exec(request.headers.get("authorization"));
    if (!bearer) return unauthorized();
    const hash = await digest(bearer[1]);
    const ticket = this.db.get("ticket");
    if (ticket?.origin !== origin || ticket.expires <= Date.now() || ticket.hash !== hash || !ticket.reader) {
      return unauthorized();
    }
    return reply(await this.apps.gateway(origin, ticket.reader));
  }

  async catalog(url) {
    if (!url.search) return reply({ manifests: [] });
    const reader = url.searchParams.get("reader");
    if (!reader || !/^[\w-]{43}$/.test(reader)) return unauthorized();
    const id = this.db.get("reader:" + reader);
    const device = id && this.db.get(id);
    if (device?.origin === url.origin && device.reader === reader) {
      return reply({ manifests: this.apps.catalog(id).map(app => app.manifest) });
    }
    // Validate a fresh pairing's empty catalog before native confirmation.
    const ticket = this.db.get("ticket");
    if (ticket?.reader === reader && ticket.origin === url.origin && ticket.expires > Date.now()) {
      return reply({ manifests: [] });
    }
    return unauthorized();
  }

  async mcp(request, origin, fixedCall) {
    const bearer = /^Bearer ([\w-]{43})$/.exec(request.headers.get("authorization") ?? "");
    if (!bearer) return unauthorized();
    const publisher = await digest(bearer[1]);
    const id = this.db.get("publish:" + publisher);
    const device = id && this.db.get(id);
    if (device?.publisher !== publisher || device.origin !== origin) return unauthorized();
    const authorized = () => !this.changing.has(id) && this.db.get(id)?.publisher === publisher;
    // Some runtimes attach an empty stream to a bodyless POST. Reject
    // payloads on the sample route without buffering caller-supplied bytes.
    if (fixedCall && request.body) {
      for await (const chunk of request.body) {
        if (chunk.byteLength) return fail(400, "Expected an empty request");
      }
    }
    const input = fixedCall ?? await readBody(request, 2 * 1024 * 1024);
    if (!authorized()) return unauthorized();
    return handleMCP(input, {
      list: () => this.apps.catalog(id).map(({ slug, version, manifest }) =>
        ({ slug, version, name: manifest.name, appId: manifest.appId })),
      publish: async args => {
        const manifest = await this.apps.publish(args, { origin, id, namespace: device.namespace, authorized });
        const { name, appId, cache } = manifest;
        // Commit before contacting the relay. An APNs outage must neither
        // roll back an available release nor pretend the phone received it.
        let notification = "failed";
        try {
          const envelope = await seal(device.encryptionPublicKey, {
            title: name, body: "离线应用 v" + cache.version + " 已发布，轻点确认安装。",
            appId, route: manifest.routes[0], drelSourceChannel: "drel.selfhosted." + origin
          });
          if (authorized() && (await this.deliver(device, envelope)).ok) notification = "accepted";
        } catch { /* Retry the identical publish to resend. */ }
        return { published: true, appId, version: cache.version, notification };
      }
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
        if (current.alias) {
          const result = await managed("unregister", { deviceKey: current.alias, deviceToken });
          if (result.removed !== true) throw fail(409, "Relay did not confirm revocation");
        }
        this.forget(current);
        this.apps.remove(id);
        this.content.removeDevice(id);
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
      let record;
      if (viaManagedRelay(this.env)) {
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
        record = { alias };
      } else {
        // Delivering straight to APNs, this Worker is the only place that
        // holds the device token; nothing about the device leaves it.
        record = { deviceToken };
      }
      if (current) this.forget(current);
      this.db.put(id, {
        deviceHash, ...record, encryptionPublicKey, watcher: ticket.watcher, origin,
        reader: ticket.reader, publisher: ticket.publisher,
        namespace: current?.namespace ?? crypto.randomUUID().replaceAll("-", "").slice(0, 20)
      });
      if (ticket.reader) this.db.put("reader:" + ticket.reader, id);
      if (ticket.publisher) this.db.put("publish:" + ticket.publisher, id);
      this.db.put("watch:" + ticket.watcher, true);
      return reply({ schema: "drel.self-hosted-registration.v1", deviceKey: key,
        pushURL: origin + "/" + key,
        message: viaManagedRelay(this.env) ? "Private gateway registered for encrypted relay" : "Private gateway registered for direct APNs" });
    } finally {
      this.registering.delete(registeringWatcher);
      this.changing.delete(id);
    }
  }

  forget({ watcher, reader, publisher }) {
    if (reader) this.db.delete("reader:" + reader);
    if (publisher) this.db.delete("publish:" + publisher);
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

  // A push that carries content may be as large as the content limit allows
  // for (base64 inside JSON); every other body stays small.
  bodyLimit() {
    return contentLimits(this.env).maxBytes * 2 + 16384;
  }

  async push(input, origin) {
    const device = await this.device(input.deviceKey);
    const owner = "device:" + await digest(input.deviceKey);
    const limits = contentLimits(this.env);
    let envelope = input.drelEnvelope, storedId;
    if (envelope !== undefined && (input.title || input.body || input.content || input.contentRef ||
        Object.keys(input).some(k => !["deviceKey", "title", "body", "drelEnvelope"].includes(k)))) {
      return fail(400, "Do not mix plaintext with an envelope");
    }
    if (envelope === undefined) {
      const { title = "", body = "", url, content, contentRef } = input;
      const contentOnly = input.contentOnly === true;
      const allowed = ["deviceKey", "content", "contentRef", ...(contentOnly ? ["contentOnly"] : ["title", "body", "url"])];
      if (typeof title !== "string" || typeof body !== "string" || (!contentOnly && !title && !body) ||
          (url !== undefined && typeof url !== "string") ||
          Object.keys(input).some(k => !allowed.includes(k))) {
        return fail(400, contentOnly ? "Expected deviceKey and content" : "Expected title, body or encrypted envelope");
      }
      if (content !== undefined && contentRef !== undefined) return fail(400, "Send content or a stored content reference, not both");
      // Stored content (ADR-0008): sealed here, kept here, referenced in the notification.
      let ref;
      if (content !== undefined) {
        const prepared = await prepareContent(content, limits);
        ref = await this.content.store(prepared, device, owner, limits);
        storedId = ref.id;
      } else if (contentRef !== undefined) {
        ref = this.content.reference(contentRef, owner);
        if (!ref) return fail(404, "No such content for this device");
      }
      if (contentOnly) return reply({ schema: contentSchema, contentRef: ref });
      envelope = await seal(device.encryptionPublicKey, {
        title, body, url, drelSourceChannel: "drel.selfhosted." + origin, ...(ref && { contentRef: ref })
      });
    }
    try {
      return await this.deliver(device, envelope);
    } catch (error) {
      // An undelivered notification must not leave its content behind.
      if (storedId) this.content.remove(storedId);
      throw error;
    }
  }

  // The phone opens a message and fetches what it references (ADR-0008). The
  // reader token is the pairing's, the one that reads the app catalog.
  async contentFetch(url) {
    const reader = url.searchParams.get("reader");
    if (!reader || !/^[\w-]{43}$/.test(reader)) return unauthorized();
    const owner = this.db.get("reader:" + reader);
    const device = owner && this.db.get(owner);
    if (device?.origin !== url.origin || device.reader !== reader) return unauthorized();
    const id = url.pathname.slice("/api/v1/content/".length);
    const envelope = this.content.fetch(id, owner);
    if (!envelope) return notFound();
    return reply({ schema: contentSchema, id, envelope });
  }

  async deliver(device, envelope) {
    if (typeof envelope === "string" && envelope.length > 3200) return fail(413, "Envelope too large");
    if (!isEnvelope(envelope)) return fail(400, "Invalid envelope");
    if (!viaManagedRelay(this.env)) return this.deliverDirect(device, envelope);
    const result = await managed("deliveries/" + device.alias, { drelEnvelope: envelope });
    if (result.code !== 200) throw fail(502, "Delivery not confirmed");
    return this.accepted(device);
  }

  // Straight to Apple with the hourly provider token. A 403 means Apple no
  // longer honours that token: fetch a fresh one once and send again.
  async deliverDirect(device, envelope) {
    if (!device.deviceToken) throw fail(410, "Device is not registered for direct delivery");
    const grant = await this.providerToken();
    if (!grant) throw fail(502, "APNs provider token unavailable");
    let status = await postAPNs(grant, device.deviceToken, envelope, envelopeMessageId(envelope));
    if (status === 403) {
      const fresh = await this.providerToken(true);
      if (!fresh) throw fail(502, "APNs provider token unavailable");
      status = await postAPNs(fresh, device.deviceToken, envelope, envelopeMessageId(envelope));
    }
    if (status !== 200) throw fail(...deliveryFailure(status));
    return this.accepted(device);
  }

  async providerToken(force = false) {
    const cached = this.db.get("apnsToken");
    const grant = await providerToken(this.env, cached, { force });
    // A grant the service refused to replace is the cached one itself.
    if (grant && grant !== cached) this.db.put("apnsToken", grant);
    return grant;
  }

  accepted(device) {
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
