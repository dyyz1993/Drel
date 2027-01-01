// Same wire format as Server/examples/drel-encrypt-and-push.mjs and CryptoKit.
export const schema = "drel.push-envelope.v1";
const utf8 = new TextEncoder();

export function encode(bytes) {
  return btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "");
}

function decode(str) {
  return Uint8Array.from(atob(str.replaceAll("-", "+").replaceAll("_", "/")), c => c.charCodeAt(0));
}

export async function digest(value) {
  return encode(new Uint8Array(await crypto.subtle.digest("SHA-256", utf8.encode(value))));
}

// Reject extra fields: the official service should receive only an opaque envelope.
export function isEnvelope(value) {
  if (typeof value !== "string" || !/^[A-Za-z0-9_-]{1,3200}$/.test(value)) return false;
  try {
    const e = JSON.parse(new TextDecoder().decode(decode(value)));
    return e?.schema === schema && Object.keys(e).length === 6 &&
      typeof e.messageID === "string" && /^[A-Za-z0-9_-]{1,128}$/.test(e.messageID) &&
      Number.isSafeInteger(e.createdAt) && Number.isSafeInteger(e.expiresAt) &&
      e.expiresAt > Date.now() / 1000 && e.expiresAt > e.createdAt &&
      e.expiresAt - e.createdAt <= 86400 &&
      typeof e.ephemeralPublicKey === "string" && /^[\w-]{43}$/.test(e.ephemeralPublicKey) &&
      typeof e.ciphertext === "string" && /^[\w-]{38,}$/.test(e.ciphertext);
  } catch {
    return false;
  }
}

// A notification lives an hour; stored content (ADR-0008) lives as long as the
// gateway keeps it, and takes the id it is stored under as its messageID.
export async function seal(publicKey, payload, { lifetime = 3600, messageID = crypto.randomUUID() } = {}) {
  const createdAt = Math.floor(Date.now() / 1000);
  const expiresAt = createdAt + lifetime;
  const recipient = await crypto.subtle.importKey("raw", decode(publicKey), "X25519", false, []);
  const pair = await crypto.subtle.generateKey("X25519", true, ["deriveBits"]);
  const secret = await crypto.subtle.deriveBits({ name: "X25519", public: recipient }, pair.privateKey, 256);
  const material = await crypto.subtle.importKey("raw", secret, "HKDF", false, ["deriveKey"]);
  const key = await crypto.subtle.deriveKey({
    name: "HKDF", hash: "SHA-256", salt: new Uint8Array(),
    info: utf8.encode([schema, messageID, createdAt, expiresAt].join("|"))
  }, material, { name: "AES-GCM", length: 256 }, false, ["encrypt"]);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const plain = utf8.encode(JSON.stringify({ ...payload, messageId: messageID }));
  const encrypted = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, key, plain);
  return encode(utf8.encode(JSON.stringify({
    schema, messageID, createdAt, expiresAt,
    ephemeralPublicKey: encode(new Uint8Array(await crypto.subtle.exportKey("raw", pair.publicKey))),
    ciphertext: encode([...iv, ...new Uint8Array(encrypted)])
  })));
}
