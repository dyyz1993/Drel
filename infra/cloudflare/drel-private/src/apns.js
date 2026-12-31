// Direct delivery to APNs (ADR-0007). The gateway seals the envelope exactly
// as it does for managed delivery, then sends it to Apple itself with the
// hourly provider token the official service hands out. The official service
// never sees the message, the recipient or the device token.
const tokenSchema = "drel.apns-provider-token.v1";
const tokenPath = "/managed-push/apns-token";
const apnsHost = "https://api.push.apple.com";
// Refresh while ten minutes remain, and keep using the current token until
// one minute before it expires if the token service cannot be reached.
const refreshMargin = 10 * 60;
const lastMinute = 60;

export function tokenService(env) {
  return env.APNS_TOKEN_URL || "https://api.drel.app" + tokenPath;
}

export function managed(env) {
  return env.DREL_MANAGED_RELAY === "1";
}

// The same request the official service sends: a fixed placeholder the
// Notification Service Extension replaces on the phone, and the envelope.
// Nothing in it carries message content.
export function opaqueAPNsPayload(envelope, messageId) {
  return {
    aps: {
      alert: { title: "加密消息", body: "🔒 已加密内容，设备将自动解密" },
      "mutable-content": 1,
      sound: "default"
    },
    title: "",
    body: "",
    messageId,
    drelEnvelope: envelope
  };
}

function validGrant(data, now) {
  return data?.schema === tokenSchema && typeof data.token === "string" &&
    /^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(data.token) &&
    data.host === apnsHost && typeof data.topic === "string" && /^[A-Za-z0-9.-]{3,128}$/.test(data.topic) &&
    Number.isSafeInteger(data.issuedAt) && Number.isSafeInteger(data.expiresAt) &&
    data.expiresAt > now + lastMinute && data.expiresAt - data.issuedAt <= 3600;
}

// Returns the grant to use, or null when no valid token is obtainable. A
// cached grant outliving its margin is kept when the service is unreachable,
// so an outage shorter than the remaining lifetime costs no delivery.
export async function providerToken(env, cached, { now = Math.floor(Date.now() / 1000), fetchImpl = fetch, force = false } = {}) {
  if (!force && cached && cached.expiresAt - now > refreshMargin) return cached;
  try {
    const response = await fetchImpl(tokenService(env), {
      redirect: "manual", signal: AbortSignal.timeout(10000), headers: { accept: "application/json" }
    });
    if (!response.ok) {
      await response.body?.cancel();
      throw new Error("token service refused");
    }
    const data = await response.json();
    if (!validGrant(data, now)) throw new Error("token service answered unexpectedly");
    return { token: data.token, topic: data.topic, host: data.host, issuedAt: data.issuedAt, expiresAt: data.expiresAt };
  } catch {
    return cached && cached.expiresAt - now > lastMinute ? cached : null;
  }
}

export function envelopeMessageId(envelope) {
  try {
    const bytes = Uint8Array.from(atob(envelope.replaceAll("-", "+").replaceAll("_", "/")), (c) => c.charCodeAt(0));
    return JSON.parse(new TextDecoder().decode(bytes)).messageID;
  } catch {
    return undefined;
  }
}

// Only Apple's status code comes back: its body is operational detail that
// must not be passed to a sender.
export async function postAPNs(grant, deviceToken, envelope, messageId, fetchImpl = fetch) {
  const response = await fetchImpl(`${grant.host}/3/device/${deviceToken}`, {
    method: "POST", redirect: "manual", signal: AbortSignal.timeout(10000),
    headers: {
      authorization: `bearer ${grant.token}`, "apns-topic": grant.topic, "apns-push-type": "alert",
      "apns-priority": "10", "content-type": "application/json"
    },
    body: JSON.stringify(opaqueAPNsPayload(envelope, messageId))
  });
  await response.body?.cancel();
  return response.status;
}

// The status a sender sees for Apple's answer. 403 is the provider token:
// expired early, or rotated away — the caller refreshes once and retries.
export function deliveryFailure(status) {
  if (status === 400 || status === 410) return [410, "APNs no longer accepts this device token; pair the device again"];
  if (status === 429) return [429, "APNs rate limit reached; retry later"];
  if (status === 403) return [502, "APNs refused the provider token"];
  return [502, "APNs did not accept the notification"];
}
