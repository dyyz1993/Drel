// A private, device-scoped catalog. Only server-built manifests can be signed.
// The SQLite object owns both the signing identity and the current bundles.
import { encode } from "./envelope.js";

const utf8 = new TextEncoder();
const mime = new Map(Object.entries({
  html: "text/html", css: "text/css", js: "text/javascript", json: "application/json",
  txt: "text/plain", svg: "image/svg+xml", png: "image/png", jpg: "image/jpeg",
  jpeg: "image/jpeg", webp: "image/webp", gif: "image/gif", woff2: "font/woff2"
}));
const maxBytes = 1024 * 1024;
export class AppError extends Error {}

function requireInput(ok, message) {
  if (!ok) throw new AppError(message);
}

function fields(value, allowed) {
  return value && typeof value === "object" && !Array.isArray(value) &&
    Object.keys(value).every(key => allowed.includes(key));
}

function bytesOf(file) {
  requireInput(typeof file.content === "string", "Expected a string for each file.");
  if (file.encoding === undefined || file.encoding === "utf8") return utf8.encode(file.content);
  requireInput(file.encoding === "base64", "Use utf8 or base64.");
  try {
    return Uint8Array.from(atob(file.content), c => c.charCodeAt(0));
  } catch { throw new AppError("Invalid base64 file."); }
}

async function sha256(data) {
  const bytes = new Uint8Array(await crypto.subtle.digest("SHA-256", data));
  return Array.from(bytes, b => b.toString(16).padStart(2, "0")).join("");
}

// Match HTMLAppGatewayOnboardingService.canonicalUnsignedPayload, including
// the cache defaults and empty capabilities_v2 that Swift re-encodes.
function canonical(value) {
  if (Array.isArray(value)) return value.map(canonical);
  if (value && typeof value === "object") {
    return Object.fromEntries(Object.keys(value).sort().map(k => [k, canonical(value[k])]));
  }
  return value;
}

async function prepare(input) {
  requireInput(fields(input, ["slug", "name", "version", "files"]), "Unexpected publish arguments.");
  const { slug, name, version, files } = input;
  requireInput(typeof slug === "string" && /^[a-z][a-z0-9-]{0,31}$/.test(slug), "Invalid slug.");
  requireInput(typeof name === "string" && name.trim() && name.length <= 60 &&
    !/[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069\ud800-\udfff]/u.test(name), "Invalid display name.");
  requireInput(Number.isSafeInteger(version) && version >= 1 && version <= 2147483647, "Use a positive integer version.");
  requireInput(Array.isArray(files) && files.length > 0 && files.length <= 64, "Include 1 to 64 files.");
  const paths = new Set();
  const resources = [];
  let total = 0;
  for (const file of files) {
    requireInput(fields(file, ["path", "encoding", "content"]), "Unexpected file fields.");
    const { path } = file;
    requireInput(typeof path === "string" && path.length <= 160 &&
      path.split("/").every(part => /^[a-zA-Z0-9_-][a-zA-Z0-9_.-]*$/.test(part) && !part.endsWith(".")),
    "Use simple relative paths without traversal.");
    const lower = path.toLowerCase();
    const type = mime.get(lower.split(".").pop());
    requireInput(type && lower.includes("."), "Unsupported file extension.");
    for (const other of paths) {
      requireInput(lower !== other && !lower.startsWith(other + "/") && !other.startsWith(lower + "/"),
        "Duplicate or conflicting file path.");
    }
    paths.add(lower);
    const bytes = bytesOf(file);
    total += bytes.byteLength;
    requireInput(total <= maxBytes, "Package exceeds 1 MiB.");
    resources.push({ path, bytes, mimeType: type });
  }
  requireInput(resources.some(f => f.path === "index.html" && f.bytes.length), "Include a nonempty index.html.");
  resources.sort((a, b) => a.path < b.path ? -1 : 1);
  const descriptors = await Promise.all(resources.map(async ({ path, bytes, mimeType }) =>
    ({ path, size: bytes.length, mimeType, sha256: await sha256(bytes) })));
  const fingerprint = await sha256(utf8.encode(JSON.stringify([name, descriptors])));
  return { slug, name, version, resources, descriptors, fingerprint };
}

export class PrivateApps {
  constructor(state) {
    this.storage = state.storage;
    this.db = state.storage.kv;
    this.sql = state.storage.sql;
    this.sql.exec(`CREATE TABLE IF NOT EXISTS assets (
      path TEXT PRIMARY KEY, app TEXT NOT NULL, mime TEXT NOT NULL, bytes BLOB NOT NULL
    )`);
    this.sql.exec("CREATE INDEX IF NOT EXISTS assets_app ON assets(app)");
  }

  async identity() {
    const stored = this.db.get("app-signing-key");
    if (stored) return stored;
    const pair = await crypto.subtle.generateKey("Ed25519", true, ["sign", "verify"]);
    const publicKey = encode(new Uint8Array(await crypto.subtle.exportKey("raw", pair.publicKey)));
    const privateKey = await crypto.subtle.exportKey("pkcs8", pair.privateKey);
    // A second first request may have completed while WebCrypto was running.
    const existing = this.db.get("app-signing-key");
    if (existing) return existing;
    const key = { publicKey, privateKey, publicKeyID: "private-" + publicKey.slice(0, 16) };
    this.db.put("app-signing-key", key);
    return key;
  }

  async gateway(origin, reader) {
    const { publicKey, publicKeyID } = await this.identity();
    return {
      id: publicKeyID, name: "Drel Private · " + new URL(origin).host, baseURL: origin,
      healthPath: "/health", manifestPath: "/api/v1/html-apps" + (reader ? "?reader=" + reader : ""),
      publicKeyID, publicKey
    };
  }

  catalog(id) {
    return this.db.get("apps:" + id) ?? [];
  }

  remove(id) {
    for (const { manifest } of this.catalog(id)) {
      this.sql.exec("DELETE FROM assets WHERE app = ?", manifest.appId);
    }
    this.db.delete("apps:" + id);
  }

  resource(path) {
    const [row] = this.sql.exec("SELECT mime, bytes FROM assets WHERE path = ?", path).toArray();
    if (!row) return new Response(null, { status: 404 });
    // These files share a hostname with the owner console. Never grant a
    // directly navigated document that origin, cookies or service workers.
    return new Response(row.bytes, { headers: {
      "content-type": row.mime, "cache-control": "private, no-store",
      "content-security-policy": "sandbox allow-scripts; default-src 'none'; script-src 'unsafe-inline' 'self'; style-src 'unsafe-inline' 'self'; img-src 'self' data:; font-src 'self'; frame-ancestors 'none'",
      "x-content-type-options": "nosniff", "referrer-policy": "no-referrer",
      "x-robots-tag": "noindex, nofollow"
    } });
  }

  async publish(input, { origin, id, namespace, authorized }) {
    const { slug, name, version, resources, descriptors, fingerprint } = await prepare(input);
    const appId = "private." + namespace + "." + slug;
    const root = "/bundles/" + crypto.randomUUID() + "/";
    const url = origin + root;
    const release = String(version);
    const packageBytes = utf8.encode(JSON.stringify({
      schemaVersion: "1", appId, version: release, entrypoint: "index.html",
      files: descriptors.map(file => ({ ...file, url: url + "files/" + file.path }))
    }));
    const manifest = {
      schemaVersion: "1", appId, name, startURL: url + "files/index.html",
      allowedOrigins: [origin], capabilities: [], capabilities_v2: [], routes: [root + "files/index.html"],
      cache: { strategy: "manifest", version: release, persistent: true, restoresLastState: true,
        resourceManifestURL: url + "package.json", resourceManifestSHA256: await sha256(packageBytes) }
    };
    const { publicKeyID, privateKey } = await this.identity();
    const key = await crypto.subtle.importKey("pkcs8", privateKey, "Ed25519", false, ["sign"]);
    const signature = await crypto.subtle.sign("Ed25519", key, utf8.encode(JSON.stringify(canonical(manifest))));
    manifest.signature = { algorithm: "ed25519", keyId: publicKeyID, value: encode(new Uint8Array(signature)) };

    // No await between the final credential/version checks and the commit.
    requireInput(authorized(), "Pairing changed. Reconnect the MCP client.");
    const catalog = this.catalog(id);
    const previous = catalog.find(app => app.slug === slug);
    if (previous?.version === version && previous.fingerprint === fingerprint) return previous.manifest;
    requireInput(!previous || version > previous.version, "Version must increase. Use list_apps to check.");
    requireInput(previous || catalog.length < 16, "Device catalog is full (16 apps).");
    this.storage.transactionSync(() => {
      this.sql.exec("DELETE FROM assets WHERE app = ?", appId);
      const insert = "INSERT INTO assets (path, app, mime, bytes) VALUES (?, ?, ?, ?)";
      this.sql.exec(insert, root + "package.json", appId, "application/json", packageBytes);
      for (const file of resources) {
        this.sql.exec(insert, root + "files/" + file.path, appId, file.mimeType, file.bytes);
      }
      this.db.put("apps:" + id, [
        ...catalog.filter(app => app.slug !== slug), { slug, version, fingerprint, manifest }
      ]);
    });
    return manifest;
  }
}
