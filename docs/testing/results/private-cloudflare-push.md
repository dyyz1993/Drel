# Private Cloudflare push verification

These checks cover the Cloudflare template, the official receipt trial and the website before release.

## Reproduce

From the repository root with Node 24 installed, run:

```sh
(cd infra/cloudflare/drel-private && npm ci && FULL_WAIT=1 npm test && npm run check)
(cd infra/cloudflare/drel-api-proxy && npm test)
node tools/test-private-relay.mjs
(cd Server/native && go test -count=1 -race ./...)
DREL_SKIP_DIAGRAMS=1 bash tools/build-drel-site.sh
python3 tools/verify-drel-site.py
```

## Local results

- Three private Worker tests passed in workerd. Pairing, rejection of ticket reuse,
  encrypted delivery, waiting, timeout, immediate receipt reads and revocation were exercised.
  The 60-second timeout was tested with the full wait enabled.
- Official Worker tests recorded 120 passes, one skip and no failures. A local
  SQLite Durable Object also handled 35 concurrent reads for one device with
  30 successes and five HTTP 429 responses. The trial is disabled unless
  `DREL_EVENT_PULL_ENABLED=1`.
- The local integration check used the existing encrypted relay and a simulated
  Apple response. The 500-byte body sample produced a 1,502-byte request to
  the relay and a 1,707-byte APNs payload.
- Both Worker dry runs passed. Website validation checked 548 links.
  Chromium at 1280 and 390 pixels exercised the setup guide and rejected invalid
  Worker hostnames. A QR decoder read a generated code. Simulated phone
  registration switched the pairing page to the private endpoint list.

- Two PrivatePushImportTests passed in a standalone Linux Swift 6.2.3 package
  containing the real SelfHostedPushConfiguration and WBKPushWireContract sources.
  SwiftLint completed with warnings. The full iOS target needs macOS.
- The website check reused the committed diagrams. The Chromium policy blocked
  the Mermaid CLI's local file when attempting to regenerate them.

## macOS and live authorization (2026-12-30)

The macOS build, the iOS tests and the native pairing entry were run on the
maintainer's Mac (Xcode 27.3, the dedicated iPhone 15 / iOS 18.3 simulator):

- The simulator app built with 0 errors. `PrivatePushImportTests` passed 3/3 and
  `PrivateOfflineBundleTests` passed 1/1 under Xcode; the earlier run of these
  tests was Linux SwiftPM only.
- 设置 → 推送通道 → 添加或管理自定义通道 renders 「粘贴服务器地址或配置码」 and
  「扫描配置码」. Tapping the scan entry shows the camera prompt with the scan
  purpose string. Denying the camera falls back to the paste alert, as the code
  intends. `scripts/scan-crash-logs.sh --json` reported `total: 0` afterwards.
- A private OAuth client for the website was created in the maintainer's account
  with the single scope `workers-scripts.edit`. The console's OAuth scope
  catalogue has no "Workers Scripts Write"; that name belongs to API token
  permission groups. The client secret was rotated once after the first value
  appeared in a local tool log. Nothing else depends on the first value.
- One live authorization was performed. The consent page showed the app name,
  the logo (transcoded by Cloudflare to a 768×768 image) and one permission,
  "Workers Editor", with no optional switches. `POST /oauth2/token` with
  `client_secret_basic` and the S256 code verifier returned a bearer token
  (3599 s, no refresh token). With that token, `GET /accounts?per_page=2`
  returned exactly one account, `GET /accounts/<id>/workers/subdomain` and
  `GET /accounts/<id>/workers/scripts` returned 200, and `GET /user` returned
  403 (the flow never calls it). `POST /oauth2/revoke` returned 200.
- The three `DREL_CF_*` variables were set on the production environment of the
  Pages project with the encrypted secret type. No deployment was triggered and
  the live site was unchanged.

Still not verified: `PUT /accounts/<id>/workers/scripts/<name>` with the
Durable Object migration and the secret binding, `PUT /accounts/<id>/workers/subdomain`
and `POST /accounts/<id>/workers/scripts/<name>/subdomain`. They only run inside
a real deployment from the website button, which appears once this change is
deployed to drel.app. For automation, note that the Pages API accepts the env
var types `plain_text` and `secret_text`; the hyphenated names in the public API
reference return HTTP 500 (code 8000000).

## Remaining verification

Real account deployment from the website button, and physical iPhone delivery,
require separate validation (the deployment was run the same night; see the
next section). The deployment button targets the template on main.
Cloudflare opens the deployed Worker via Visit, where the owner enters the
pairing secret. This review does not publish any service.

## First real deployment (2026-12-30 → 12-31)

Run on the maintainer's account after PR #185 reached drel.app.

- **Live flow, twice, under `workers-scripts.edit`.** The consent page asked
  for one permission, "Workers Editor". `POST /deploy/finish` answered 502 in
  about 212 ms and the page said 「未完成自动部署 — 无法确认部署结果」— the
  `network` fallback. The Worker list was identical before and after: nothing
  was created.
- **The same code outside the browser, with a real token.** `provision.js`
  was driven from Node with an instrumented `fetch`: the token exchange,
  `GET /accounts` and `GET …/workers/subdomain` answered 200;
  `PUT …/workers/scripts/drel-…` answered 403
  「No access to the specified resource.」; the revoke answered 200; the result
  was `{"error":"permissions"}`. The live function said `network` for the
  same flow for a different reason — the workerd `redirect` refusal below.
  `request()` also used to throw on a body that is not JSON; that is fixed
  in this change, with tests for a plain-text 403 and an HTML 502.
- **Requesting the scope before registering it.** With the client still on
  `workers-scripts.edit`, an authorization URL asking for
  `workers-scripts.write` was redirected back at once with
  `error=invalid_scope`: "The OAuth 2.0 Client is not allowed to request
  scope 'workers-scripts.write'."
- **Registering the scope.** The console's picker offers Admin, Edit and two
  read tiers for Workers; the catalogue (`GET /api/v4/oauth/scopes`, 414
  entries) has `workers-scripts.write`. It was registered with the dashboard's
  own `PATCH /api/v4/accounts/<account>/oauth_clients/<client>` with
  `{"scopes":["workers-scripts.write"]}`: 200, the secret untouched, every
  other field unchanged. A `GET` afterwards read the new list; the console
  still draws it as "Edit".
- **With `workers-scripts.write`.** The consent page asks for "Workers
  Scripts Write". The same instrumented run: token, accounts, subdomain,
  `PUT` upload, `POST …/subdomain` (enable) and revoke all 200, result 200
  with an `https://drel-<id>.<subdomain>.workers.dev` origin.
  `GET <origin>/health` answered `{"status":"ok","relay":"managed-encrypted"}`.
  The pairing secret of that gateway is kept in the maintainer's private
  directory; it is not in the repository.
- **Why the live function said `network`: the route runs in workerd, not
  Node.** workerd accepts `fetch(url, { redirect: "error" })` only behind the
  `fetch_redirect_error` compatibility flag, and the Pages project has no
  flags (`wrangler pages download config drel`: compatibility date
  `2026-08-25`). A local `wrangler pages dev` copy of the unchanged route,
  with that date and no flags, answered
  `{"error":"network","stage":"authorization"}` in 17 ms: the token exchange
  threw before any request left, which is why the two live flows created
  nothing — they never reached the 403. Node accepts `redirect: "error"`, so
  the Node runs above could not show it. The route now sends
  `redirect: "manual"` — a 3xx fails `response.ok` the same way, and the
  token is never sent to a redirect target — and needs no flag.
- **A regression test at the route level.** `provision.test.mjs` had run the
  uploaded modules in workerd, but the route itself only under Node. It now
  also drives `/deploy/start` and `/deploy/finish` through a workerd with the
  production date and no flags, against a stand-in for Cloudflare's OAuth and
  API endpoints, and checks that the upload and the subdomain enable reached
  it. With `redirect: "error"` restored it fails with the live answer,
  `{"error":"network","stage":"authorization"}`, and the stand-in sees no
  request; with the fix all five tests pass (Node 24.22.3, 0.75 s). Since
  this change the Repository Conventions job runs the same file.
- **Live, after the fix (2026-12-31; PR #195, website deployment run
  52831403909 on `27a0c4b`).** From the maintainer's signed-in browser:
  `/self-hosted/` showed 「授权 Cloudflare 并部署 ↗」; the consent page asked
  for one permission, "Workers Scripts Write"; `POST /deploy/finish`
  answered 200 in 2.8 s (502 in 212 ms the night before); the page showed
  `https://drel-2d598ad6398a4d08ab486a.dyyz1993.workers.dev` and a pairing
  QR code; `GET <origin>/health` answered 200
  `{"status":"ok","relay":"managed-encrypted"}`; the account's Worker list
  went from 107 to 108 with exactly that name. The page did not show the
  revocation warning, which is unhidden only when the finish response
  carries `revokeFailed`: the token revocation was confirmed. These runs
  left two test gateways in the maintainer's account,
  `drel-bb9d278e08ff45198aaa08` and `drel-2d598ad6398a4d08ab486a`; their
  pairing secrets are in the maintainer's private directory, not here.
  Still not verified: scanning that pairing QR code with a physical iPhone,
  which needs build 188.

## APNs provider token for private gateways (2026-12-31, ADR-0007)

- `node --test test/managed-push.test.js` in `infra/cloudflare/drel-api-proxy`
  (Node 24.22.3): 4/4. The new case hands two callers the same token after one
  signing, rotates once the stored token is 50 minutes old and records the
  token's own issue time, refuses POST (405) and a missing key (503); with the
  service disabled the new path answers 404 like every other managed path.
- Not verified here: delivery with that token against Apple. That belongs to
  the private gateway's direct mode and is recorded with it.

## Direct delivery from the private gateway (2026-12-31, ADR-0007)

All in workerd through Miniflare (Node 24.22.3), with the token service and
Apple replaced by a stand-in that records every request and asserts its
origin; nothing reaches the network.

- `npm test` in `infra/cloudflare/drel-private`: 9/9.
  - The five existing cases run with `DREL_MANAGED_RELAY=1` and pass
    unchanged: managed delivery is as it was.
  - A gateway without the binding registers, pushes and revokes while the
    stand-in sees, in order, one `GET /managed-push/apns-token` and then
    only requests to `api.push.apple.com/3/device/<token>` — never a
    pairings, register, deliveries or unregister call. The first push
    carries `authorization: bearer <token 1>` and `apns-topic`; the body
    holds the placeholder alert, `mutable-content: 1`, empty `title` and
    `body`, the envelope's message id and the envelope, and decrypts (with
    the device's X25519 private key, in the test) to the title and body that
    were sent; the raw request contains neither plaintext nor the device
    key, pairing token or watch token. The second push reuses the token. An
    answer of 403 from Apple fetches the token once more and sends again
    with `<token 2>`. Apple's 410 and 429 reach the sender as 410 and 429.
    With the token service answering 503 and the cached token still valid,
    delivery carries on. Revocation leaves nothing upstream.
  - `publish_offline_app` through `/self-hosted/sample` notifies through
    Apple alone, and the sealed notification decrypts to the sample's name.
  - The APNs request the gateway builds is compared field by field with the
    official service's `opaqueAPNsPayload` for the same envelope: equal.
  - The grant helper, driven with a fixed clock: no request while more than
    ten minutes remain; one request at ten minutes; a cached grant survives
    a 503 until its last minute and then yields nothing; a grant for another
    host, an expired one or a non-JWT is refused.
  - Mutation check: with the 403 refresh branch disabled, the direct case
    fails at that push with 502 instead of 200; restored, it passes.
- `node tools/test-private-relay.mjs` (the real official registry, Apple
  replaced): still green, now explicitly on managed delivery.
- `node --test infra/cloudflare/drel-deploy/provision.test.mjs`: 5/5, with
  `apns.js` in the uploaded snapshot.
- Not verified here: delivery with a real provider token to a physical
  iPhone. It needs the official Worker deployed first (the token endpoint
  does not exist in production yet) and build 188 paired with a gateway
  deployed from the new template.

## The Go relay fetches the same token (2026-12-31, ADR-0007)

`cd Server/native && go test -count=1 -race ./...` (Go 1.25.0, darwin/amd64):
`ok drel-selfhosted 2.984s`. The token service and Apple are `httptest`
stubs; nothing reaches the network.

- `TestAPNsTokenFromDrelInsteadOfASignedKey`: with `DREL_APNS_TOKEN_URL`
  set and no `APNS_*` value at all, two sends make one `GET
  /managed-push/apns-token` and two requests to Apple, each carrying
  `authorization: bearer <token>` and `apns-topic` taken from the grant, not
  from config. When Apple answers 403 the relay fetches the token once more
  and sends again with the new one. With the token service answering 503
  and the cached token still valid, the cached token is kept; with 30
  seconds left it is refused. A grant naming another host, or a token that is
  not a JWT, is refused.
- `TestTokenModeNeedsNoKeyAndSignsNothing`: `newAPNS` needs no key file in
  token mode and holds no key; key mode still fails without the file.
  `/health` reports `apnsReady: true` and `apnsDelivery: "token"`.
- Not verified here: a deployed Go relay sending with a real token. The
  official token endpoint has to be live first.

