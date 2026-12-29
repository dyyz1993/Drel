import { generateKeyPairSync } from "node:crypto";
import assert from "node:assert/strict";
import { fileURLToPath } from "node:url";
import { createRequire } from "node:module";
// Run after npm ci in infra/cloudflare/drel-private. Neither service is deployed.
// Use the real official encrypted relay and replace only its Apple transport.
const here = new URL("../infra/cloudflare/drel-private/", import.meta.url);
process.chdir(fileURLToPath(here));
const { Miniflare, convertV4MiniflareOptions } =
    createRequire(here)("miniflare");
const { ManagedPushRegistry, handleManagedPush } = await import(
    new URL("../drel-api-proxy/src/managed-push.js", here)
);
const storage = new Map();
storage.put = storage.set;
const env = {
    DREL_MANAGED_PUSH_ENABLED: "1",
    APNS_AUTH_KEY_P8: generateKeyPairSync("ec", {
        namedCurve: "prime256v1",
    }).privateKey.export({ format: "pem", type: "pkcs8" }),
    APNS_KEY_ID: "TEST",
    APNS_TEAM_ID: "TEST",
    APNS_TOPIC: "test",
};
const registry = new ManagedPushRegistry({ storage }, env);
env.MANAGED_PUSH_REGISTRY = { idFromName: (s) => s, get: () => registry };
const original = globalThis.fetch;
let bytes = [];
globalThis.fetch = async (url, opts) => {
    if (!String(url).startsWith("https://api.push.apple.com/")) {
        assert.match(String(url), /^http:\/\/(localhost|127\.0\.0\.1)(:|\/)/);
        return original(url, opts);
    }
    assert(!opts.body.includes("sample"));
    bytes.push(Buffer.byteLength(opts.body));
    return new Response(null, { status: 200 });
};
const secret = crypto.randomUUID();
const mf = new Miniflare(
    convertV4MiniflareOptions({
        modules: ["src/index.js", "src/envelope.js", "src/pair.js"].map(
            (path) => ({ path, type: "ESModule" }),
        ),
        compatibilityDate: "2026-08-25",
        compatibilityFlags: ["enable_request_signal"],
        bindings: { PAIRING_SECRET: secret },
        durableObjects: {
            GATEWAY: { className: "PrivateGateway", useSQLite: true },
        },
        outboundService: async (req) => {
            const body = await req.text();
            if (req.url.includes("/deliveries/"))
                bytes.push(Buffer.byteLength(body));
            const res = await handleManagedPush(
                new Request(req.url, {
                    method: "POST",
                    headers: req.headers,
                    body: body || undefined,
                }),
                env,
            );
            const out = await res.text();
            if (req.url.includes("/deliveries/"))
                bytes.push(Buffer.byteLength(out));
            return new Response(out, {
                status: res.status,
                headers: res.headers,
            });
        },
    }),
);
const deviceKey = crypto.randomUUID(),
    deviceToken = "a".repeat(64);
async function call(path, data) {
    const r = await mf.dispatchFetch("https://private.example.com" + path, {
        method: "POST",
        headers: {
            "content-type": "application/json",
            authorization: "Bearer " + secret,
        },
        body: JSON.stringify(data),
    });
    const body = await r.json();
    assert.equal(r.status, 200, body.message);
    return body;
}
try {
    const { pairingToken } = await call("/self-hosted/pairings");
    await call("/self-hosted/register", {
        pairingToken,
        deviceToken,
        deviceKey,
        encryptionPublicKey: generateKeyPairSync("x25519").publicKey.export({
            format: "jwk",
        }).x,
    });
    console.log(
        "body | caller -> private | private -> official | official -> APNs | official -> private | private -> caller (bytes)",
    );
    for (const n of [100, 500, 1000]) {
        bytes = [];
        const input = { deviceKey, title: "sample", body: "x".repeat(n) };
        const res = await call("/push", input);
        assert.equal(bytes.length, 3);
        assert.ok(bytes[1] <= 4096);
        console.log(
            n,
            JSON.stringify(input).length,
            ...bytes,
            JSON.stringify(res).length,
        );
    }
    const revoked = await call("/unregister", { deviceToken, key: deviceKey });
    assert.equal(revoked.removed, true);
    assert.ok(![...storage.keys()].some((key) => key.startsWith("recipient:")));
} finally {
    await mf.dispose();
    globalThis.fetch = original;
}
