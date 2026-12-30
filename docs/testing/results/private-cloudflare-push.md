# Private Cloudflare push verification

These checks cover the Cloudflare template, the official receipt trial and the website before release.

## Reproduce

From the repository root with Node 24 installed, run:

```sh
(cd infra/cloudflare/drel-private && npm ci && FULL_WAIT=1 npm test && npm run check)
(cd infra/cloudflare/drel-api-proxy && npm test)
node tools/test-private-relay.mjs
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
require separate validation. The deployment button targets the template on main.
Cloudflare opens the deployed Worker via Visit, where the owner enters the
pairing secret. This review does not publish any service.
