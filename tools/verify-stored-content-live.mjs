#!/usr/bin/env node
// Stored content (ADR-0008) on a deployed private Cloudflare gateway or a
// self-hosted Go relay — the whole round trip without a phone: this script
// plays the phone.
//
//   node tools/verify-stored-content-live.mjs <private-json> [markdown-file]
//
// The private file (mode 600) holds {"origin": "...", "secret": "..."}: the
// gateway's base URL and its pairing secret. A Go relay issues pairing tickets
// to whoever can reach it and ignores the secret. Nothing secret is printed.
// With NODE_USE_ENV_PROXY=1 HTTPS_PROXY=... when *.workers.dev needs a proxy
// (Node 24, or 22.21 and later; on older Node the setting is ignored and the
// connection goes out directly).
//
// One push is attempted with a device token Apple will refuse, to see that the
// real path — the provider token, then Apple — reports it and never says
// "sent". Nothing is delivered.
import { readFileSync } from "node:fs";
import { createHash, createDecipheriv, createPublicKey, diffieHellman, generateKeyPairSync, hkdfSync, randomBytes } from "node:crypto";

const [privatePath, markdownPath] = process.argv.slice(2);
if (!privatePath) {
  console.error("usage: node tools/verify-stored-content-live.mjs <private-json> [markdown-file]");
  process.exit(2);
}
const { origin, secret } = JSON.parse(readFileSync(privatePath, "utf8"));
const markdown = markdownPath ? readFileSync(markdownPath, "utf8") :
  "# 周报（线上验证）\n\n" + "这一段是从部署好的私有网关取回的：通知里只有引用，正文点开才拉。\n\n".repeat(40) + "\nLIVE-STORED-CONTENT-MARKER";

let pass = 0, fail = 0;
const check = (name, ok, detail = "") => {
  console.log(`${ok ? "PASS" : "FAIL"}: ${name}${detail ? " (" + detail + ")" : ""}`);
  ok ? pass++ : fail++;
};
const summary = () => { console.log(`Summary: ${pass} passed, ${fail} failed`); process.exit(fail ? 1 : 0); };
const call = async (path, { body, bearer, method = body ? "POST" : "GET" } = {}) => {
  const response = await fetch(origin + path, {
    method, redirect: "error", signal: AbortSignal.timeout(30_000),
    headers: { "content-type": "application/json", ...(bearer && { authorization: "Bearer " + bearer }) },
    body: body && JSON.stringify(body),
  });
  const text = await response.text();
  let json; try { json = JSON.parse(text); } catch {}
  return { status: response.status, json, text };
};
const sha256 = data => createHash("sha256").update(data).digest("hex");

// A device: a fresh X25519 identity, paired and registered. The reader token
// that opens stored content travels with the registration: the gateway names
// it in the gateway document's catalog path, the Go relay in the registration.
// The gateway document (signed HTML apps) is optional — a relay deployed
// without a signing key answers 503 there — so it is reported, not required.
async function pairDevice() {
  const keys = generateKeyPairSync("x25519");
  const pairing = await call("/self-hosted/pairings", { method: "POST", bearer: secret });
  const ticket = pairing.json?.pairingToken;
  const gateway = await call("/api/v1/gateway", { bearer: ticket });
  const deviceKey = randomBytes(18).toString("base64url");
  const registered = await call("/self-hosted/register", {
    body: { deviceKey, deviceToken: randomBytes(32).toString("hex"),
      encryptionPublicKey: keys.publicKey.export({ format: "jwk" }).x, pairingToken: ticket, platform: "ios", appVersion: "live-check" },
  });
  const catalogReader = gateway.json?.manifestPath ? new URL(gateway.json.manifestPath, origin).searchParams.get("reader") : null;
  return { keys, deviceKey, reader: catalogReader ?? registered.json?.reader ?? null, pairing: pairing.status, gateway: gateway.status, registered: registered.status };
}
// The phone's side of the envelope, from docs/api/drel-selfhosted-push.md.
function open(keys, encoded) {
  const e = JSON.parse(Buffer.from(encoded, "base64url"));
  const publicKey = createPublicKey({ format: "jwk", key: { kty: "OKP", crv: "X25519", x: e.ephemeralPublicKey } });
  const shared = diffieHellman({ privateKey: keys.privateKey, publicKey });
  const key = hkdfSync("sha256", shared, "", [e.schema, e.messageID, e.createdAt, e.expiresAt].join("|"), 32);
  const data = Buffer.from(e.ciphertext, "base64url");
  const decipher = createDecipheriv("aes-256-gcm", key, data.subarray(0, 12));
  decipher.setAuthTag(data.subarray(-16));
  return Buffer.concat([decipher.update(data.subarray(12, -16)), decipher.final()]);
}

const health = await call("/health");
check("the service answers /health", health.status === 200 && health.json?.status === "ok", `status ${health.status}, version ${health.json?.version ?? "?"}`);
const descriptor = await call("/.well-known/drel-push.json");
check("descriptor names the content path and limit", descriptor.status === 200 && typeof descriptor.json?.contentPath === "string" && Number(descriptor.json?.contentMaxBytes) > 0,
  `contentPath=${descriptor.json?.contentPath} contentMaxBytes=${descriptor.json?.contentMaxBytes}`);

const device = await pairDevice();
check("a device paired and registered", device.pairing < 300 && device.registered === 200,
  `pairings ${device.pairing}, register ${device.registered}`);
console.log(`INFO: gateway document answered ${device.gateway}${device.gateway === 200 ? " (the reader token comes from its catalog path)" : " (the reader token comes from the registration)"}`);
check("the device holds a 43-character reader token", /^[A-Za-z0-9_-]{43}$/.test(device.reader ?? ""), `${(device.reader ?? "").length} chars`);
if (fail) summary();

// Store only — the path a sender who seals the notification themselves takes.
const stored = await call("/self-hosted/content", { body: { deviceKey: device.deviceKey, content: { kind: "markdown", markdown } } });
const ref = stored.json?.contentRef;
check("POST /self-hosted/content answers a contentRef (id, path, kind, bytes, sha256)",
  stored.status === 200 && stored.json?.schema === "drel.content.v1" && /^[A-Za-z0-9_-]{22}$/.test(ref?.id ?? "") && ref?.kind === "markdown" && Number.isInteger(ref?.bytes) && /^[0-9a-f]{64}$/.test(ref?.sha256 ?? ""),
  `status ${stored.status}` + (ref ? `, id ${ref.id.length} chars, kind ${ref.kind}, ${ref.bytes} bytes` : ""));
if (!ref?.path) summary();

// The phone fetches it on open.
const fetched = await call(ref.path + "?reader=" + device.reader);
check("GET the content with the device's reader token", fetched.status === 200 && fetched.json?.schema === "drel.content.v1" && fetched.json?.id === ref.id, `status ${fetched.status}`);
let plain = Buffer.alloc(0);
try { plain = open(device.keys, fetched.json?.envelope); } catch (error) { check("the envelope opens with the device's key", false, String(error?.message ?? error)); }
if (plain.length) {
  const document = JSON.parse(plain.toString("utf8"));
  check("the envelope opens with the device's key to the markdown that was sent", document.schema === "drel.content.v1" && document.kind === "markdown" && document.markdown === markdown,
    `${plain.length} bytes`);
  check("what the reference announced matches what was opened", plain.length === ref.bytes && sha256(plain) === ref.sha256);
}

// Another device, a made-up token and no token get nothing.
const other = await pairDevice();
check("another device's reader token is refused with 404", (await call(ref.path + "?reader=" + other.reader)).status === 404);
check("a made-up reader token is refused with 401", (await call(ref.path + "?reader=" + randomBytes(32).toString("base64url"))).status === 401);
check("no reader token is refused with 401", (await call(ref.path)).status === 401);
check("an unknown id is 404", (await call(ref.path.replace(ref.id, "AAAAAAAAAAAAAAAAAAAAAA") + "?reader=" + device.reader)).status === 404);

// The real delivery path, with a device token Apple refuses. (That a refused
// push leaves no stored content behind is covered by the gateway's own test,
// which captures the notification; here its id never leaves Apple's request.)
const refused = await call("/push", { body: { deviceKey: device.deviceKey, title: "周报", body: "点开查看" } });
check("a push for a token Apple refuses is reported, not 'sent'", refused.status >= 400, `status ${refused.status}`);

summary();
