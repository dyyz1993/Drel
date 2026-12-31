// Stored push content (ADR-0008): sealed to the phone's key, kept in the
// gateway, fetched by reference when the message is opened. The gateway holds
// ciphertext only; the fetch needs the pairing's reader token.
import { encode, schema, seal } from "./envelope.js";

const utf8 = new TextEncoder();
const contentSchema = "drel.content.v1";
const kinds = new Set(["markdown", "html", "package"]);
// One SQLite row holds at most 8 MB; the envelope is base64url text, so four
// million characters leave room for the columns beside it.
const chunkChars = 4 * 1024 * 1024;
const day = 86400;
const MiB = 1024 * 1024;

export function contentLimits(env) {
  const number = (name, fallback, min, max) => {
    const raw = Number(env[name]);
    return raw >= min && raw <= max ? raw : fallback;
  };
  return {
    maxBytes: number("DREL_CONTENT_MAX_BYTES", 8 * MiB, 1024, 64 * MiB),
    retentionDays: number("DREL_CONTENT_RETENTION_DAYS", 30, 1, 365),
    fetchedRetentionDays: number("DREL_CONTENT_FETCHED_RETENTION_DAYS", 7, 1, 365),
    maxTotalBytes: number("DREL_CONTENT_MAX_TOTAL_BYTES", 200 * MiB, 1024, 5000 * MiB)
  };
}

function base64Bytes(value) {
  const std = value.replaceAll("-", "+").replaceAll("_", "/");
  if (!/^[A-Za-z0-9+/]*={0,2}$/.test(std) || std.replace(/=+$/, "").length % 4 === 1) return null;
  try { return Uint8Array.from(atob(std), c => c.charCodeAt(0)); } catch { return null; }
}

function fail(status, message) {
  return Response.json({ code: status, message }, { status, headers: { "cache-control": "no-store" } });
}

// Validates the sender's `content` and returns what will be sealed: the
// payload, its bytes and digest (taken with the id in place, so the phone can
// check what it decrypted against the reference) and the id itself.
export async function prepareContent(input, limits) {
  const bad = message => { throw fail(400, message); };
  if (!input || typeof input !== "object" || Array.isArray(input)) bad("Expected a content object");
  const { kind, entry } = input;
  if (!kinds.has(kind)) bad("content.kind must be markdown, html or package");
  const field = kind === "package" ? "package" : kind;
  const allowed = kind === "package" ? ["kind", "package", "entry"] : ["kind", field];
  if (Object.keys(input).some(key => !allowed.includes(key))) bad("Unexpected field in content");
  if (typeof input[field] !== "string" || !input[field].length) bad("content." + field + " must be a nonempty string");
  let payload;
  if (kind === "package") {
    const bytes = base64Bytes(input.package);
    // The phone unpacks and checks every entry; here only the shape is known.
    if (!bytes || bytes.length < 4 || bytes[0] !== 0x50 || bytes[1] !== 0x4b) bad("content.package must be base64 zip data");
    if (entry !== undefined && (typeof entry !== "string" || !/^[\w.-]+(?:\/[\w.-]+)*\.html$/.test(entry) || entry.includes(".."))) {
      bad("content.entry must be a relative .html path");
    }
    payload = { schema: contentSchema, kind, package: input.package, entry: entry ?? "index.html" };
  } else {
    payload = { schema: contentSchema, kind, [field]: input[field] };
  }
  const id = encode(crypto.getRandomValues(new Uint8Array(16)));
  payload.messageId = id;
  const plain = utf8.encode(JSON.stringify(payload));
  if (plain.length > limits.maxBytes) throw fail(413, "Content exceeds DREL_CONTENT_MAX_BYTES");
  const sha256 = new Uint8Array(await crypto.subtle.digest("SHA-256", plain));
  return { id, kind, payload, bytes: plain.length, sha256: [...sha256].map(b => b.toString(16).padStart(2, "0")).join("") };
}

export class PrivateContent {
  constructor(state) {
    this.storage = state.storage;
    this.sql = state.storage.sql;
    this.sql.exec(`CREATE TABLE IF NOT EXISTS content (
      id TEXT PRIMARY KEY, device TEXT NOT NULL, kind TEXT NOT NULL, bytes INTEGER NOT NULL,
      sha256 TEXT NOT NULL, envelope_bytes INTEGER NOT NULL, created_at INTEGER NOT NULL, fetched_at INTEGER
    )`);
    this.sql.exec(`CREATE TABLE IF NOT EXISTS content_chunks (
      content_id TEXT NOT NULL, seq INTEGER NOT NULL, data TEXT NOT NULL, PRIMARY KEY (content_id, seq)
    )`);
  }

  // Seals to the device and stores; returns the reference the notification carries.
  // `device` is the pairing record, `owner` its key in this object.
  async store(prepared, device, owner, limits) {
    const id = prepared.id;
    const envelope = await seal(device.encryptionPublicKey, prepared.payload, {
      lifetime: limits.retentionDays * day, messageID: id
    });
    // Milliseconds, not seconds: several pushes can land in one second, and
    // eviction must take the oldest of them, not a random one.
    const now = Date.now();
    this.sql.exec("DELETE FROM content_chunks WHERE content_id = ?", id);
    this.sql.exec("DELETE FROM content WHERE id = ?", id);
    this.storage.transactionSync(() => {
      this.sql.exec("INSERT INTO content (id, device, kind, bytes, sha256, envelope_bytes, created_at, fetched_at) VALUES (?, ?, ?, ?, ?, ?, ?, NULL)",
        id, owner, prepared.kind, prepared.bytes, prepared.sha256, envelope.length, now);
      for (let seq = 0, at = 0; at < envelope.length; seq++, at += chunkChars) {
        this.sql.exec("INSERT INTO content_chunks (content_id, seq, data) VALUES (?, ?, ?)", id, seq, envelope.slice(at, at + chunkChars));
      }
    });
    this.collect(limits, now);
    return {
      id, path: "/api/v1/content/" + id, kind: prepared.kind, bytes: prepared.bytes, sha256: prepared.sha256
    };
  }

  // The reference must exist and belong to this device, or a push would carry a path to nothing.
  reference(value, owner) {
    const id = typeof value === "string" ? value : value && typeof value === "object" ? value.id : null;
    if (typeof id !== "string" || !/^[\w-]{22}$/.test(id)) return null;
    const [row] = this.sql.exec("SELECT kind, bytes, sha256 FROM content WHERE id = ? AND device = ?", id, owner).toArray();
    return row ? { id, path: "/api/v1/content/" + id, kind: row.kind, bytes: row.bytes, sha256: row.sha256 } : null;
  }

  remove(id) {
    this.sql.exec("DELETE FROM content_chunks WHERE content_id = ?", id);
    this.sql.exec("DELETE FROM content WHERE id = ?", id);
  }

  removeDevice(device) {
    const ids = this.sql.exec("SELECT id FROM content WHERE device = ?", device).toArray().map(row => row.id);
    for (const id of ids) this.remove(id);
  }

  // Marks the content fetched and hands back the sealed envelope;
  // false when it belongs to another device, null when it does not exist.
  fetch(id, owner) {
    if (!/^[\w-]{22}$/.test(id)) return null;
    const now = Date.now();
    const [row] = this.sql.exec("SELECT device FROM content WHERE id = ?", id).toArray();
    if (!row) return null;
    if (row.device !== owner) return false;
    this.sql.exec("UPDATE content SET fetched_at = ? WHERE id = ? AND fetched_at IS NULL", now, id);
    const chunks = this.sql.exec("SELECT data FROM content_chunks WHERE content_id = ? ORDER BY seq", id).toArray();
    return chunks.map(chunk => chunk.data).join("");
  }

  // Drops what is past its retention, then the oldest until the total fits.
  collect(limits, now = Date.now()) {
    this.sql.exec("DELETE FROM content WHERE created_at < ? OR (fetched_at IS NOT NULL AND fetched_at < ?)",
      now - limits.retentionDays * day * 1000, now - limits.fetchedRetentionDays * day * 1000);
    this.sql.exec("DELETE FROM content_chunks WHERE content_id NOT IN (SELECT id FROM content)");
    let total = this.sql.exec("SELECT total(envelope_bytes) AS total FROM content").toArray()[0]?.total ?? 0;
    if (total <= limits.maxTotalBytes) return;
    for (const row of this.sql.exec("SELECT id, envelope_bytes FROM content ORDER BY created_at, id").toArray()) {
      this.remove(row.id);
      total -= row.envelope_bytes;
      if (total <= limits.maxTotalBytes) break;
    }
  }

  total() {
    return this.sql.exec("SELECT count(*) AS count, total(envelope_bytes) AS total FROM content").toArray()[0];
  }
}

export { contentSchema };
