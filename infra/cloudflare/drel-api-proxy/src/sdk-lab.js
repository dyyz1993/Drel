// SDK Lab feedback (Drel issue #50): the in-app capability playground posts
// redacted, truncated request/response logs so a bug report arrives with its
// evidence. Authenticated with the same paired device key the rest of the
// official surface uses; stored in D1; rate limited per device.
//
//   POST /api/v1/sdk-feedback
//   Authorization: Bearer <deviceKey>          (paired official device)
//   { appVersion, build, sdkVersion, os, deviceModel,
//     entries: [{ action, direction, status, durationMs, payload }],
//     message }
//   -> 201 { id } | 400 | 401 | 413 | 429 | 503

const FEEDBACK_LIMIT_BYTES = 64 * 1024;
const PAYLOAD_LIMIT_BYTES = 16 * 1024;
const PAYLOAD_HEAD_BYTES = 12 * 1024;
const RATE_LIMIT_PER_HOUR = 5;
const MAX_ENTRIES = 200;
const DEVICE_KEY_PATTERN = /^[A-Za-z0-9_-]{6,128}$/;
// Field name heuristics: anything that smells like a credential is replaced
// before a byte reaches storage, whatever the client already redacted.
const SENSITIVE_KEY = /token|key|secret|password|authorization|cookie|grant/i;
const GRANT_QUERY = /(\/__grant)\?[^\s"'<>\\]*/g;
const ALLOWED_ORIGINS = new Set(["https://drel.app", "https://www.drel.app"]);
const TEXT_LIMITS = {
  appVersion: 32,
  build: 32,
  sdkVersion: 32,
  os: 64,
  deviceModel: 64,
  message: 2000,
};

const encoder = new TextEncoder();

function json(value, status = 200, headers = {}) {
  return new Response(JSON.stringify(value), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
      "x-content-type-options": "nosniff",
      ...headers,
    },
  });
}

function corsHeaders(request) {
  const origin = request.headers.get("origin") || "";
  if (!ALLOWED_ORIGINS.has(origin)) return {};
  return {
    "access-control-allow-origin": origin,
    "access-control-allow-methods": "POST, OPTIONS",
    "access-control-allow-headers": "authorization, content-type",
    "access-control-max-age": "86400",
    vary: "Origin",
  };
}

function byteLength(text) {
  return encoder.encode(text).length;
}

/* ── payload hygiene ──────────────────────────────────────────────── */

function redactValue(value, keyName, depth) {
  if (depth > 32) return "[depth limit]";
  if (Array.isArray(value)) return value.map((item) => redactValue(item, null, depth + 1));
  if (value && typeof value === "object") {
    const result = {};
    for (const [name, item] of Object.entries(value)) {
      result[name] = SENSITIVE_KEY.test(name) ? "[redacted]" : redactValue(item, name, depth + 1);
    }
    return result;
  }
  if (typeof value === "string") return value.replace(GRANT_QUERY, "$1?[redacted]");
  return value;
}

/** Redact and truncate one payload string. Returns the stored text plus its
 *  pre-truncation size so the UI can show how much was dropped. */
export function sanitizePayload(payload) {
  let text = typeof payload === "string" ? payload : JSON.stringify(payload ?? null);
  if (typeof text !== "string") text = String(text);
  try {
    text = JSON.stringify(redactValue(JSON.parse(text), null, 0));
  } catch {
    text = text.replace(GRANT_QUERY, "$1?[redacted]");
  }
  const originalBytes = byteLength(text);
  if (originalBytes <= PAYLOAD_LIMIT_BYTES) return { text, truncated: false, originalBytes };
  const head = text.slice(0, PAYLOAD_HEAD_BYTES);
  const tail = text.slice(-2048);
  const omitted = originalBytes - byteLength(head) - byteLength(tail);
  return {
    text: `${head}\n…[omitted ${omitted} bytes]…\n${tail}`,
    truncated: true,
    originalBytes,
  };
}

/* ── request validation ───────────────────────────────────────────── */

function cleanText(value, limit) {
  return typeof value === "string" ? value.trim().slice(0, limit) : "";
}

/** Returns { value } or { error }. Unknown fields are dropped. */
export function validateFeedback(body) {
  if (!body || typeof body !== "object" || Array.isArray(body)) return { error: "body must be a JSON object" };
  if (!Array.isArray(body.entries)) return { error: "entries must be an array" };
  if (body.entries.length > MAX_ENTRIES) return { error: `entries exceeds ${MAX_ENTRIES}` };

  const entries = [];
  for (const [index, entry] of body.entries.entries()) {
    const where = `entries[${index}]`;
    if (!entry || typeof entry !== "object") return { error: `${where} must be an object` };
    const action = cleanText(entry.action, 128);
    if (!action) return { error: `${where}.action is required` };
    if (entry.direction !== "in" && entry.direction !== "out") return { error: `${where}.direction must be in or out` };
    const status = cleanText(entry.status, 32);
    if (!status) return { error: `${where}.status is required` };
    let durationMs = null;
    if (entry.durationMs != null) {
      if (typeof entry.durationMs !== "number" || !Number.isFinite(entry.durationMs) || entry.durationMs < 0) {
        return { error: `${where}.durationMs must be a non-negative number` };
      }
      durationMs = Math.round(entry.durationMs);
    }
    const sanitized = entry.payload == null ? { text: "", truncated: false, originalBytes: 0 } : sanitizePayload(entry.payload);
    entries.push({ action, direction: entry.direction, status, durationMs, payload: sanitized.text, payloadTruncated: sanitized.truncated, payloadOriginalBytes: sanitized.originalBytes });
  }

  return {
    value: {
      appVersion: cleanText(body.appVersion, TEXT_LIMITS.appVersion),
      build: cleanText(body.build, TEXT_LIMITS.build),
      sdkVersion: cleanText(body.sdkVersion, TEXT_LIMITS.sdkVersion),
      os: cleanText(body.os, TEXT_LIMITS.os),
      deviceModel: cleanText(body.deviceModel, TEXT_LIMITS.deviceModel),
      entries,
      message: cleanText(body.message, TEXT_LIMITS.message),
    },
  };
}

/* ── device auth (same paired-key check as /api/v1/html-apps) ─────── */

async function pairedDeviceFailure(env, deviceKey) {
  const namespace = env.OFFICIAL_PUSH_REGISTRY;
  if (!namespace) return json({ error: "device registry unavailable" }, 503);
  try {
    const stub = namespace.get(namespace.idFromName("official-push-v1"));
    const response = await stub.fetch(`https://official-push/device?key=${encodeURIComponent(deviceKey)}`);
    if (!response.ok) return json({ error: "Invalid device key" }, 401);
    return null;
  } catch {
    return json({ error: "device registry unavailable" }, 502);
  }
}

async function sha256Hex(text) {
  const digest = await crypto.subtle.digest("SHA-256", encoder.encode(text));
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

/* ── route ────────────────────────────────────────────────────────── */

export async function handleSdkFeedback(request, env) {
  const cors = corsHeaders(request);
  if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (request.method !== "POST") {
    return json({ error: "Method not allowed" }, 405, { allow: "POST, OPTIONS", ...cors });
  }

  const authorization = request.headers.get("authorization") || "";
  const deviceKey = authorization.startsWith("Bearer ") ? authorization.slice(7).trim() : "";
  if (!deviceKey) return json({ error: "Missing device key" }, 401, cors);
  if (!DEVICE_KEY_PATTERN.test(deviceKey)) return json({ error: "Invalid device key" }, 401, cors);
  const denied = await pairedDeviceFailure(env, deviceKey);
  if (denied) return denied;

  const store = env.SDK_FEEDBACK;
  if (!store) return json({ error: "feedback store unavailable" }, 503, cors);

  const declared = Number(request.headers.get("content-length") || "0");
  if (declared > FEEDBACK_LIMIT_BYTES) {
    return json({ error: "feedback exceeds 64 KB" }, 413, { ...cors, "retry-after": "0" });
  }
  const raw = await request.text();
  if (byteLength(raw) > FEEDBACK_LIMIT_BYTES) return json({ error: "feedback exceeds 64 KB" }, 413, cors);

  let body;
  try {
    body = JSON.parse(raw);
  } catch {
    return json({ error: "body must be valid JSON" }, 400, cors);
  }
  const validated = validateFeedback(body);
  if (validated.error) return json({ error: validated.error }, 400, cors);
  const feedback = validated.value;

  const deviceKeyHash = await sha256Hex(deviceKey);
  try {
    const recent = await store
      .prepare("SELECT COUNT(*) AS count FROM sdk_feedback WHERE device_key_hash = ? AND created_at > datetime('now', '-1 hour')")
      .bind(deviceKeyHash)
      .first();
    if (Number(recent?.count ?? 0) >= RATE_LIMIT_PER_HOUR) {
      return json({ error: "Rate limit exceeded: 5 feedback reports per device per hour" }, 429, { ...cors, "retry-after": "3600" });
    }
    const id = crypto.randomUUID();
    await store
      .prepare(
        "INSERT INTO sdk_feedback (id, created_at, device_key_hash, app_version, build, sdk_version, os, device_model, entries_json, message) " +
          "VALUES (?, datetime('now'), ?, ?, ?, ?, ?, ?, ?, ?)"
      )
      .bind(
        id,
        deviceKeyHash,
        feedback.appVersion,
        feedback.build,
        feedback.sdkVersion,
        feedback.os,
        feedback.deviceModel,
        JSON.stringify(feedback.entries),
        feedback.message
      )
      .run();
    return json({ id }, 201, cors);
  } catch {
    return json({ error: "feedback store unavailable" }, 503, cors);
  }
}

/** Router entry: returns null for paths this module does not own. */
export async function handleSdkLab(request, env) {
  if (new URL(request.url).pathname !== "/api/v1/sdk-feedback") return null;
  return handleSdkFeedback(request, env);
}
