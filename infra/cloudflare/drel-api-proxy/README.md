# Official Drel API Worker

`api.drel.app` is the public origin for the official Drel push and HTML-app
gateway. Since 2026-10-26 this Cloudflare Worker serves the API directly; it no
longer proxies to the retired legacy backend Swift relay. The `UPSTREAM_ORIGIN`
variable stays commented in `wrangler.jsonc` only as an explicit rollback
switch and must not be re-enabled for normal production traffic.

The Worker also contains the **disabled-by-default**
`drel.managed-encrypted-push.v1` service. When deliberately enabled, only
`/managed-push/*` and `/.well-known/drel-managed-push.json` expose that
service. It stores the APNs device token plus the iPhone's X25519 public key in
a Durable Object and signs an opaque APNs request with the Drel-operated
credential. The Worker never accepts `title`, `body`, URL, or other plaintext
fields at that endpoint.

`GET /managed-push/apns-token` is the one exception to the rule that delivery
passes through this Worker (ADR-0007). It hands a private gateway the APNs
provider token — the same one this Worker sends with — together with its issue
and expiry time, the APNs host and the topic, so the gateway can deliver to
APNs itself. The registry keeps one token per 50 minutes for the whole fleet
and signs at most that often; a gateway that delivers on its own never sends
this service a message, a recipient or a device token. The endpoint needs no
credential: its token grants what the published community key already grants
(`Server/community-apns/README.md`).

## Secret boundary

Store these **only as Cloudflare Worker secrets**, never in Git, GitHub Actions
variables, build logs, or `.dev.vars`:

- `DREL_MANAGED_PUSH_ENABLED` — exact value `1` enables the managed surface.
- `APNS_AUTH_KEY_P8` — the topic-specific Apple provider key, including PEM armor.
- `APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_TOPIC` — signing identity metadata;
  production Drel uses `com.webbridgekit.superapp`.
- `DREL_PUSH_AT_EDGE` — exact value `1` serves the official push surface at the edge.
- `DREL_REGISTERED_GATEWAYS` — the JSON-array allowlist of self-hosted gateways
  that may send app notifications through the official channel. It is a registry,
  not a private key.

The GitHub Actions deployment is deliberately limited to
`CLOUDFLARE_ACCOUNT_ID` and an account/zone-scoped `CLOUDFLARE_API_TOKEN`. GitHub
deploys source but cannot read or replace APNs secrets.

## Registered gateway push

A self-hosted gateway can send an app notification through the official channel
only after its origin is registered in `DREL_REGISTERED_GATEWAYS`. The secret is
a JSON array:

```json
[
  {
    "origin": "https://hub.example.com",
    "keyId": "gw-2026-11-27",
    "publicKey": "<base64url of the 32-byte raw Ed25519 public key>"
  }
]
```

`origin` must use https. An unset or empty secret means no gateway is
registered. A gateway publishes `publicKeyID` and `publicKey` from
`GET https://<gateway>/api/v1/gateway`; the gateway operator gives that response
to the official-channel operator, who stores it in the secret.

The gateway must use JSON `POST https://api.drel.app/push` with `deviceKey` and
`drelSourceChannel: "drel.selfhosted.<gateway-origin>"`. The request includes:

- `X-Drel-Gateway-Timestamp` — Unix seconds, within 10 minutes of server time.
- `X-Drel-Gateway-Signature` — base64url of Ed25519 over
  `UTF-8("drel.gateway-push.v1\n" + timestamp + "\n" + hex SHA-256 of the raw
  request body)`, signed with the 32-byte seed stored as
  `GATEWAY_PRIVATE_KEY`.
- `X-Drel-Gateway-Key-Id` — optional.

Once accepted, the tag is relayed to the phone in its canonical form
(`drel.selfhosted.` plus the lowercase origin without a trailing slash), so a
gateway's messages always land in the same self-hosted channel.

`Server/examples/drel-official-gateway-push.mjs` builds and signs this request;
`DREL_PUSH_URL` overrides the endpoint. Bark-style query-parameter URLs cannot
carry the source tag. Unregistered, unsigned, stale, or invalid gateway pushes
return 403. A `DREL_REGISTERED_GATEWAYS` value that is set but is not a JSON
array returns 503 instead of silently unregistering every gateway. Ordinary
official-identity pushes may not name an HTML app unless
that app is an official built-in app or is registered with the official gateway
and visible to that device; the official gateway answers 403 otherwise, and
503 while its manifest registry cannot be reached. End-to-end-encrypted pushes are
opaque to the server and are therefore outside this allowlist. Official-channel
deliveries consume the official channel's request quota.

## Deployment

### Deploying your own instance

The committed `wrangler.jsonc` is the production configuration: it owns the
`api.drel.app` custom domain and the `drel-api-proxy` worker name. To deploy an
independent copy, change both before the first deploy:

```bash
npx wrangler login
# In wrangler.jsonc: set "name" to your own worker name, remove the "routes"
# block, and set "workers_dev": true (or point "routes" at a zone you own).
npm run test
npm run check
npx wrangler secret put APNS_AUTH_KEY_P8      # plus APNS_KEY_ID / APNS_TEAM_ID / APNS_TOPIC
npm run deploy
```

Durable Object migrations in the file create their own storage per worker, so
an independent instance never shares state with the official deployment.

An operator without an Apple developer account can use Drel's intentionally
published community key to run this push Worker for the stock official App.
Set `APNS_AUTH_KEY_P8` to the contents of
`../../../Server/community-apns/AuthKey_4M53447M36.p8`,
`APNS_KEY_ID=4M53447M36`, `APNS_TEAM_ID=B45VZCNYU3`, and
`APNS_TOPIC=com.webbridgekit.superapp`. That key works only with production
TestFlight/App Store tokens for the official topic and can be revoked
independently; see [`Server/community-apns/README.md`](../../../Server/community-apns/README.md).

### Official deployment

```bash
cd infra/cloudflare/drel-api-proxy
npm run test
npm run check
npm run deploy
```

The `custom_domain` route owns `api.drel.app`; do not add a direct CNAME to a
self-hosted relay or the retired `:8443` Swift service.

## Verification

```bash
curl -sS https://api.drel.app/health
curl -sSI https://api.drel.app/health
npm run test:approval
```

The health response must contain `servedBy: "edge"` and the current
`DREL_EDGE_VERSION`. Before changing the app's bundled default URL, also verify
`/register`, push routing, and `/api/v1/html-apps`. `/ws/stream` belonged to the
retired Swift relay and is intentionally not an official Worker route.

## SDK Lab feedback (issue #50)

The in-app SDK playground ("SDK 能力调试") reports redacted, truncated
request/response logs through this Worker. The skill index the same screen
shows is **not** served here: `drel.app` is a Cloudflare Pages project
(`drel`, direct upload) that owns the apex domain, so
`https://drel.app/skills.json` is a static file generated by
`tools/build-drel-skills-index.mjs` from `docs/site/skills/index.json`; the app
applies `?v=<sdkVersion>` client-side (`latest` keeps everything).

### `POST /api/v1/sdk-feedback`

- Auth: `Authorization: Bearer <deviceKey>` — the same paired official device
  key that registers apps on `/api/v1/html-apps` (checked against
  `OFFICIAL_PUSH_REGISTRY`). Missing/malformed/unpaired → `401`; nothing is
  stored before authentication succeeds.
- Body (≤ 64 KB, else `413`):
  `{ appVersion, build, sdkVersion, os, deviceModel, message?, entries: [{ action, direction: "in"|"out", status, durationMs?, payload? }] }`
  with at most 200 entries; malformed → `400`.
- Server-side hygiene runs again before storage: keys matching
  `token|key|secret|password|authorization|cookie|grant` become `[redacted]`,
  `/__grant?…` queries are dropped, each payload is cut to 16 KB (head 12 KB +
  tail 2 KB with an `omitted N bytes` marker) and stored as text.
- Rate limit: 5 reports per device key per hour → `429` with `Retry-After: 3600`.
- Success: `201 { id }`. Missing D1 binding or failed insert → `503`.
- CORS: only `https://drel.app` / `https://www.drel.app` (`POST, OPTIONS`,
  `authorization, content-type`).

Storage: D1 database `drel-sdk-feedback`, binding `SDK_FEEDBACK`, table
`sdk_feedback` (`migrations/0001_sdk_feedback.sql`). Only a SHA-256 of the
device key is stored (`device_key_hash`), never the key.

### One-time setup (needs an approved deploy window)

```bash
cd infra/cloudflare/drel-api-proxy
wrangler d1 create drel-sdk-feedback          # paste the id into wrangler.jsonc
wrangler d1 migrations apply drel-sdk-feedback --remote
npm run test && npm run check
wrangler deploy
```

Local: `wrangler d1 migrations apply drel-sdk-feedback --local` then
`wrangler dev --local` (unpaired keys answer `401` because the local registry
is empty).

## Delivery receipt trial

Enable the new route explicitly with `DREL_EVENT_PULL_ENABLED=1` alongside
`DREL_PUSH_AT_EDGE=1`. It returns 404 when disabled. No wait endpoint is
registered on the official Worker. The receipt applies to the official push
registry only. Managed encrypted relays keep receipts on their own Worker.

```sh
curl -i -X POST https://api.drel.app/api/v1/events/pull \
  -H "Authorization: Bearer $DEVICE_KEY"
```

Keep this key in a trusted backend. It also grants push access. Do not put it
in an AI prompt. Return only the status and timestamp to the caller.
Use `?since=<Unix milliseconds>` to check for a newer receipt. A successful
request returns `status` of `empty` or `accepted`, with `acceptedAt` in Unix
milliseconds for the latest APNs acceptance since the current registration.
There are no message contents, user-supplied identifiers or codes in the response.
Acceptance does not confirm display or successful authentication.

Each registered APNs token shares 30 requests per UTC day across its push
keys, including empty results and repeat reads. The response includes
`quota.limit`, `quota.remaining` and `quota.resetAt` (Unix milliseconds).
HTTP 429 includes Retry-After in seconds, a private deployment link and
[support@drel.app](mailto:support@drel.app). The existing app inbox sync does
not use this allowance. For more volume use the [private template](../drel-private/README.md).

## Approval state

`ApprovalRegistry` is a Durable Object keyed by approval `requestId`. Native
`poll` and `webhook` approvals are recorded after APNs accepts the push;
`thirdParty` approvals are render-only and never create an official status row.
Authenticated clients use:

```text
GET  /api/v1/approvals/{requestId}
POST /api/v1/approvals/{requestId}/respond
```

Both require `Authorization: Bearer <deviceKey>`. The first valid response wins,
increments `revision`, and later responses return `409`. Expired requests become
`expired`; records survive Worker restarts in Durable Object storage.
