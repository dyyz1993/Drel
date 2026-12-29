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

## Remaining verification

The macOS build, native pairing UI, real account deployment, and physical
iPhone delivery require separate validation. The deployment button targets the
template on main. Cloudflare opens the deployed Worker via Visit, where the owner
enters the pairing secret. This review does not publish any service.
