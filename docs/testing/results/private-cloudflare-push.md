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

## Where it goes: the animated figure (2026-12-31)

The sequence diagram that this branch first showed under the one-click button
was dropped: it was too much for the people the page is written for (the
owner's verdict: too complex). The developer-facing diagram ("Where every
key lives") keeps the redrawn version for the private gateway
(`docs/diagrams/key-trust-sequence.mmd`, rendered 1818 × 2309; CI renders and
compares it). In its place, a click-to-play component:

- `docs/site/assets/flow.js` and `flow.css` are the only source of the
  component. The self-hosted page loads them under `/assets/`; the Worker's
  own pairing page loads `/flow.js` and `/flow.css` from the Worker itself
  (`bootstrap.js` serves them from the module `flow-source.js`, uploaded the
  same way as the QR library; `tools/build-drel-deploy.mjs` puts both files
  into `snapshot.flow`; the manual deployment copies them into `public/`).
  The callback page on drel.app loads the site's copy. The scripts keep the
  page's nonce; the stylesheet is allowed from the page's own origin.
- One row of stations — your script → your Worker → Apple → your iPhone —
  and a second journey, publish an app: AI assistant through MCP → your
  Worker → Apple → your iPhone, then the package back from the Worker along
  a dashed arc. Drel hangs below the Worker with a permanent "issues tokens
  only" tag; when the message reaches the Worker an amber token tag flies
  from Drel onto the envelope and rides with it to Apple, where it is handed
  over. The caption and a collapsible table say who handles what; Drel's row
  says it handles the token only. English and Chinese; the language follows
  the page's `[lang]` and re-renders when the toggle is used.
- `node --test infra/cloudflare/drel-deploy/provision.test.mjs`: 6/6 after
  `node tools/build-drel-deploy.mjs`. In workerd the uploaded modules answer
  `/flow.js` with `text/javascript; charset=utf-8` and `/flow.css` with
  `text/css; charset=utf-8`, byte-identical to the snapshot; the Worker's
  pairing page carries the figure after the form and before the QR slot, the
  stylesheet link and a deferred `<script src="/flow.js" nonce="…">`, nothing
  from drel.app; the callback page names the site's copies; its policy is
  `style-src 'unsafe-inline' 'self'` with scripts nonce-only. The page script
  runs against a fake document whose bare-tag lookup returns decoy nodes: the
  QR code and the pairing link still reach the QR slot, and the `load` handler
  removes the figure when no player mounted (a gateway deployed without the
  files) and keeps it when one did. `node --test test/gateway.test.js` in
  `drel-private`: 9/9.
- The prototype (`原型/数据怎么流-点击动画.html`, not in the repository) was
  verified first on a borrowed Linux box in headless Chrome: both journeys at
  1280 and 390 px as frame sequences, the card's height constant through a
  play, zero console errors, `prefers-reduced-motion` finishing in 3.1 s
  without movement, `design-lint.mjs` 0 violations, `audit.mjs` 0 must-fix
  (4 before: the tag was dimmed with its container, 2.75:1). Faults found
  by those frames, never on main: a station that becomes opaque forms no
  stacking context, so the icon covered the envelope once it arrived — the
  lines and the moving parts are now two SVG layers; a redraw during a play
  dropped the moving nodes — a `busy` flag, and `play()` forces its own draw
  (a plain `draw()` after `busy = true` was a no-op and mis-measured the
  bubble variant); the caption reserved two lines while some steps needed
  four on a phone and the card jumped 46 px — it now reserves the tallest
  step of the journey.
- The integrated pages, rendered from this branch in headless Chrome on the
  development Mac (load 5, through the machine's idle gate), in
  `evidence/2026-12-30-pr185-rollout/flow-demo/site/` of the project ledger:
  `/self-hosted/` at 1280 and 390 px in Chinese and English, idle and
  through both journeys (12 frames each, 600 ms apart), the figure frozen
  halfway between the Worker and Apple, and the Worker's pairing page
  (`pairingPage()` output with the two files beside it) with the figure
  closed, open, and playing. Zero console errors in every run. Before and
  after, measured on the element: the figure went from 1162 px tall at
  1280 px (1057 px at 390 px, a diagram that needed a zoom link) to 537 px
  (635 px at 390 px) with the notification journey.
- Not verified: the live pages after the deployment, a gateway deployed with
  the new files (the deployed Worker's `/flow.js` was only exercised in
  workerd), a real phone, and the Safari engine — all captures are Chrome.

## Live after PR #197 was deployed (2026-12-31)

The official Worker went out as run 52876410708 (main `f58d8b5`); these
readings were taken from a Mac on a direct connection in China.

- `GET https://api.drel.app/health` → `{"status":"ok","version":"2026.12.31-apns-token","apnsReady":true,"servedBy":"edge"}`.
- `GET https://api.drel.app/managed-push/apns-token` → 200 with the keys
  `schema, token, issuedAt, expiresAt, host, topic, envelopeSchema`:
  `schema` `drel.apns-provider-token.v1`, `host` `https://api.push.apple.com`,
  `topic` `com.webbridgekit.superapp`, lifetime 3600 s, the token a JWT in
  three parts. `POST` to the same path → 405. The token's value was not
  printed or saved (it was passed to curl through a mode-600 header file
  that was deleted afterwards).
- **Apple accepts that token.** One `curl --http2` request with it to
  `api.push.apple.com/3/device/<random 64-hex token>` →
  `400 {"reason":"BadDeviceToken"}`: the bearer token was honoured and
  nothing was delivered, since the device token is fake. The same request
  without a bearer token → `403 {"reason":"MissingProviderToken"}`.
- **The Go relay in token mode, for real.** Built from `Server/native` at
  `191776c`, started with `DREL_APNS_TOKEN_URL` and no `APNS_*` value.
  `/health` → `{"apnsDelivery":"token","apnsReady":true,"status":"ok","version":"2026.12.31-go-apns-token"}`.
  A pairing ticket, a registration with a random 32-byte public key and a
  fake device token, then two pushes: both answered 502 `APNs delivery
  failed`, and the relay logged `APNs 400 Bad Request: {"reason":"BadDeviceToken"}`
  twice — the relay fetched the live token, Apple honoured it, and the only
  thing wrong was the fake device token. The second push reused the token.
  The relay was stopped and its directory removed afterwards.
- Not verified yet: delivery to a physical iPhone with a gateway deployed
  from the new template (needs build 188 paired with such a gateway), and a
  Go relay deployed outside a development machine.

## Stored content (2026-12-31, ADR-0008)

The same workerd setup as above (Node 25.2.1 on this run); the token service
and Apple are stand-ins, nothing reaches the network. One test,
`long content is stored sealed, referenced in the notification and fetched
with the pairing's reader token`, covers the whole path with
`DREL_CONTENT_MAX_BYTES=4096` and `DREL_CONTENT_MAX_TOTAL_BYTES=11000`.

- `node --test test/gateway.test.js` in `infra/cloudflare/drel-private`: 10/10.
- A markdown push with `content` stores the text sealed to the device's key
  and sends Apple a notification that decrypts to the title and body only —
  no `markdown` field — plus a `contentRef` whose `bytes` and `sha256` match
  the plaintext the test builds itself. The envelope fetched with
  `GET /api/v1/content/{id}?reader=` decrypts, with the device's X25519
  private key, to the markdown that was sent, and its lifetime is the
  retention period (30 days), not an hour. The response is `no-store`.
- The fetch needs the pairing's reader token: no token, the device key and
  the wait token each get 401; an unknown id and a malformed id get 404. A
  second paired device's reader token gets 404 for the first device's
  content, and a push from the second device naming the first device's
  `contentRef` gets 404.
- A `package` is stored and returned the same way, `entry` defaulting to
  `index.html`; `POST /self-hosted/content` returns a reference without
  notifying anyone, and a later `/push` with that `contentRef` carries it.
  Shapes that are refused with 400: an unknown kind, a package that is not
  zip data, an `entry` with `..`, two content fields, `content` and
  `contentRef` together. A text over the limit gets 413.
- A notification Apple refuses (410) leaves no content behind: the fetch
  answers 404.
- The total cap evicts the oldest first: three stored envelopes, then three
  of 4023 bytes each under an 11000-byte cap, leave the last two fetchable
  (200) and the other four gone (404).
- `POST /unregister` deletes the device's content: the old reader token is
  401, and a new pairing of the same key cannot reference it (404).
- Mutation check, each restored afterwards: the notification without its
  `contentRef` fails the test; a fetch that ignores the owning device fails
  it (200 instead of 404 for the other device); a fetch that accepts any
  reader fails it (200 instead of 401).
- `node tools/test-private-relay.mjs`: exit 0, the byte table unchanged.
- `node --test infra/cloudflare/drel-deploy/provision.test.mjs`: 5/5, with
  `content.js` in the uploaded snapshot.
- Not verified here: a deployed gateway storing real content, and the phone
  fetching and rendering it. The app does not read `contentRef` yet; that is
  the client change that follows, and the Go relay gets the same contract in
  its own change.

## The Go relay stores the same content (2026-12-31, ADR-0008)

`cd Server/native && go test -count=1 -race ./...` (Go 1.25.0): `ok
drel-selfhosted 1.766s`. Apple is an `httptest` stub that records every
request and answers the statuses a test queues; nothing reaches the network.

- `TestStoredContentIsSealedReferencedAndFetched`, with a 4096-byte content
  limit and an 11000-byte total: a phone pairs with a real X25519 identity
  and the registration answers a reader token. A markdown push with
  `content` sends Apple a notification that keeps its title and body, has no
  `markdown`, and carries a `contentRef` (22-character id, `path`, `kind`).
  `GET /api/v1/content/{id}?reader=` answers the envelope `no-store`; opened
  in the test with the phone's private key — a routine written from the
  contract, not the relay's — it yields the markdown that was sent, its
  `sha256` and length equal to the reference, and a lifetime of 30 days.
- The fetch refuses no token, a malformed token, the device key and an
  unknown token with 401, and an unknown or malformed id with 404. A second
  paired phone's reader token gets 404 for the first phone's content, and a
  push from the second phone naming that reference gets 404.
- A `package` is stored and returned with `entry` `index.html`;
  `POST /self-hosted/content` stores without notifying anyone, and a later
  push with that reference carries it. Refused with 400: an unknown kind, a
  field that is not the kind's, a missing text, a package that is not zip
  data, an `entry` with `..`, two content fields, `content` beside
  `contentRef`, a reference beside a `drelEnvelope`, and a Bark-surface POST
  with content (which would have dropped it). Over the limit: 413. `JSON
  null` counts as absent.
- A notification Apple answers 410 leaves no content behind (the fetch is
  404). The total cap evicts the oldest first: `[404, 404, 404, 404, 200,
  200]` over six stored contents. `POST /unregister` deletes the device's
  content and its reader token stops working. A registration without a
  reader token — a phone paired before this release — gets 409 with "pair
  the phone again" for a push with content and for `/self-hosted/content`.
- `TestStoredContentSurvivesARestartAndCollects`: a second store over the
  same directory serves what the first wrote; an envelope file without an
  index entry is removed at startup and an entry without its file is dropped;
  the first fetch is recorded; at the next write content older than the
  retention and content fetched more than a week ago are deleted from the
  index and the disk, and fresh content is kept.
- `TestContentLimitsClampWhatTheEnvironmentSays`: defaults are 64 MiB, 1
  GiB, 30 and 7 days; a value below the floor falls back to the default and
  one above the ceiling is clamped; the environment is read with surrounding
  space tolerated and a non-number ignored.
- `TestContentEnvelopeInteroperatesWithNode`: an envelope sealed by the
  relay opens in Node's WebCrypto with the documented algorithm (the one the
  Cloudflare gateway and the Node sender use), and one sealed there with a
  30-day lifetime opens with the relay's phone-side routine — both ways,
  byte for byte. The test skips where `node` is not installed.
- Mutation check, each restored afterwards: a notification without its
  `contentRef`, a fetch that ignores the owning device, a fetch that accepts
  an unknown reader, HKDF without the `|` separators, and a refused
  notification that keeps its content each fail the suite.
- Not verified here: a deployed Go relay storing real content for a real
  phone. The app's side is recorded in `stored-content-app.md`, whose
  simulator gate runs this relay locally.

## The template's wrangler build (2026-12-31, hotfix after #198)

Found by running `wrangler dev` on main `f79b0a6`: the custom build
(`build.command` in `infra/cloudflare/drel-private/wrangler.jsonc`, added
by #198 to copy the figure's `flow.js` and `flow.css` into `public/`) said
`../../docs/site/assets/…` — two directories up from the template, which
is `infra/docs`, not the site. Every `wrangler dev`, `wrangler deploy` and
Deploy button run stopped at the copy ("No such file or directory"). The
drel.app one-click route was not affected: its snapshot carries the figure
by its own module (`drel-deploy/bootstrap.js`).

- `node --test test/*.test.js` in `infra/cloudflare/drel-private` (Node
  24): **11/11** — the ten gateway cases and the new
  `test/build.test.js`, which runs `build.command` from the template
  directory and checks `public/flow.js` and `public/flow.css` exist and
  equal the site's, and `public/qr.js` exists. Bad sample first: with the
  command as #198 wrote it the test fails on the same `cp` errors.
- `npx wrangler deploy --dry-run --outdir …`: exit 0, custom build runs,
  `Total Upload: 66.32 KiB / gzip: 19.97 KiB`.
- `npx wrangler dev --local --port 8799` with a throwaway
  `PAIRING_SECRET`: `/health` `{"status":"ok","relay":"managed-encrypted"}`
  (with `DREL_MANAGED_RELAY=1`), `/flow.js` `200 text/javascript` 26729
  bytes, `/flow.css` `200 text/css` 12447, `/qr.js` `200` 56694.
- Against that local gateway, the stored-content round trip a self-hoster
  can run without a phone (`live-stored-content.mjs`, kept with the
  rollout evidence): **12 passed, 0 failed** — descriptor
  `contentPath=/api/v1/content/{id}`, `contentMaxBytes=8388608`; pairing,
  gateway document with a 43-character reader, registration;
  `POST /self-hosted/content` → `contentRef` (22-char id, 4155 bytes);
  `GET` → `drel.content.v1`, opened with the device's key to the markdown
  sent, `bytes` and `sha256` equal to the reference; another device's
  reader 404, a made-up reader 401, no reader 401, unknown id 404; a push
  reported `502` through the managed relay stand-in rather than "sent".
- CI: the Repository Conventions job now runs
  `node --test test/*.test.js` in the template directory, so the gateway's
  own tests and its build run on every pull request.
- Not verified: a Deploy button run on Cloudflare's own build environment
  (same command, same working directory by its documentation — inferred).

## The figure's story tabs (2026-12-31, fix after #198)

Noticed on the deployed site on 2026-12-31: after the second story was
chosen the stage showed it, and the highlight stayed on the first tab.

- Cause: the story tabs are a `role="tablist"` and the highlight is drawn by
  `[aria-selected="true"]` (`flow.css`). `setCopy()` was the only place that
  set the attribute, and it runs on mount and on a language change; the
  tab's click handler called `loadStory()`, which changed the story and the
  stage and left the attribute alone. `loadStory()` sets it now, so every
  way to a story — a tab, the language switch, the mount — leaves the
  tablist saying which story is showing.
- Where it shows: `/self-hosted/` on drel.app and the one-click callback
  page (it loads the site's copy) take the fix with the site. A gateway's
  own pairing page loads `/flow.js` from the Worker and carries the copy it
  was deployed with, so a gateway deployed before this fix keeps the old
  file until it is deployed again.
- `tools/verify-site-flow.mjs` loads a page that carries the figure, chooses
  every story, returns to the first and flips the page's language, and reads
  which tab carries `aria-selected` and which tab's background is painted;
  it fails when either is not the chosen tab. It runs through
  `tools/cloud-browser.mjs`.
- Measured on GitHub's `ubuntu-latest` runner (run 52963356390, Chrome 159,
  430 and 1280 px — the cloud browser was not launching instances that hour,
  `LaunchBrowser` timed out on both of its machines, and the development Mac
  must not start Chrome):
  - Before, against drel.app as deployed: **11 passed, 2 failed** — after
    「Publish an app」 was chosen the stage read "AI assistant | Your Worker |
    Apple | Your iPhone" and `aria-selected` was `[true, false]`, the first
    tab painted white.
  - After, against a preview of the fix: **13 passed, 0 failed** at both
    widths — `[false, true]`, the second tab painted; back on the first story
    its stations return; the language switch keeps the chosen story.
  - The check's first version called every tab whose background differed
    from all the others highlighted, which with two tabs is both of them. The
    readings of the first run (52962993381) showed it failing on a correct
    highlight; it was corrected on the same branch. That run had also gone
    green on a failing check, because `tee` gave the step its own exit
    status; the step runs under `pipefail` now.
- The cloud browser launched instances again at 12:34 UTC; the same check,
  from the development Mac, read **11 passed, 2 failed** on the unfixed
  site — the runner's readings, line for line.
- Live after the deployment (run 52968477725, from `d7e43db`, the head of
  the pull request, whose tree is main `b816e84`'s): `/assets/flow.js` is
  26845 bytes, byte-identical to the file on main, with the fix in it and
  no trace of the old line. Through the cloud browser against drel.app:
  **13 passed, 0 failed** at 430 and 1280 px — `aria-selected=[false,
  true]` with「Publish an app」chosen, the second tab painted.
- A gateway's own pairing page does not take it from the site. The second
  gateway's `/flow.js`, fetched on 2026-12-31 after the deployment, is
  26729 bytes, byte-identical to the file before the fix: a gateway keeps
  the copy it was deployed with. The site's deployment rebuilt the snapshot
  the one-click route uploads, so a gateway deployed from now on carries
  the fixed file (by how the snapshot is built — not deployed again to
  see).
- Not verified: the Safari engine.

## Stored content, live (2026-12-31)

- The site went out as run 52958238520, built from `ci/verify-08b6a11`
  (`04dd46f`, an empty commit on main `08b6a11`; the deploy gate needs green
  checks on the ref, and main's own run had lost its runner to the simulator
  suites). Read back from drel.app: `/self-hosted/` 26690 bytes,
  `/assets/flow.js` 26729, `/assets/flow.css` 12447, `/deploy/available`
  `{"enabled":true}`. Before the deploy the live site was compared file by
  file with the build: 111 files, 101 identical; what differed was the
  figure's page and assets and the developer diagram.
- A second gateway was then deployed through the one-click route on drel.app
  from the signed-in console (the owner's account; screenshots and notes in
  the project ledger,
  `evidence/2026-12-30-pr185-rollout/one-click-stored/`). The consent screen
  asked for one permission, "Workers Scripts Write"; the account's `drel-*`
  Workers went from 8 to 9. `/health` `{"status":"ok","relay":"apns-direct"}`;
  the descriptor names `contentPath=/api/v1/content/{id}` and
  `contentMaxBytes=8388608`, so the template it uploaded carries #199; the
  Worker's own `/flow.js` is 26729 bytes and `/flow.css` 12447.
- `node tools/verify-stored-content-live.mjs` against that gateway (Node 24,
  `*.workers.dev` through the proxy): **13 passed, 0 failed** — `/health`;
  the descriptor; pairing and registration; a 43-character reader from the
  gateway document's catalog path; `POST /self-hosted/content` → a
  `contentRef` (22-character id, 4155 bytes); `GET` with the reader →
  `drel.content.v1`, opened with the device's key to the markdown that was
  sent, `bytes` and `sha256` as the reference announced; another device's
  reader 404, a made-up reader 401, no reader 401, an unknown id 404; a push
  for a device token Apple refuses answered `410`, not "sent".
- Not verified: a real iPhone opening a stored message (build 188 paired with
  such a gateway).

## The Go relay on Linux (2026-12-31)

The relay is deployed on Linux hosts and had only ever been run on the
development Mac.

- GitHub-hosted `ubuntu-latest`, Go 1.26.12 (run 52963356390, job "Go relay
  on Linux"; the workflow lived on a branch that is not merged):
  `go vet ./...` quiet, `go test ./...` → `ok drel-selfhosted 0.136s`,
  `CGO_ENABLED=0 go build -trimpath` → 10.7 MB. Started in token mode
  (`DREL_APNS_TOKEN_URL=https://api.drel.app/managed-push/apns-token`, no
  `APNS_*` value) on the runner's loopback. `node
  tools/verify-stored-content-live.mjs`: **13 passed, 0 failed** — the same
  readings as against the gateway, with `contentMaxBytes=67108864`, the
  reader from the registration, and the refused push answered `502`. The
  relay's own log: `APNs delivery failed for registered recipient: APNs 400
  Bad Request: {"reason":"BadDeviceToken"}` — it fetched the live token,
  Apple honoured it, and only the device token was fake.
- The same on the development Mac (Go 1.25.0, loopback): **13 passed, 0
  failed**, the same log line.
- What the script had to learn for the relay: `GET /api/v1/gateway` is the
  signed-HTML-apps document and answers `503 Gateway signing key is not
  configured` on a relay without one, and the reader token comes with the
  registration. The first run of the script against a relay failed on that
  503; it reports the document's status now instead of requiring the
  document.
- Not verified: a relay installed as a service on a host of its own
  (systemd, a domain, TLS) — the runner's loopback is not that; a real
  iPhone.
