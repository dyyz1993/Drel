# Private Cloudflare offline app verification

## Scope

One private Worker with an existing SQLite Durable Object, one pairing ticket,
one confirmed gateway, device-specific MCP publishing and a signed web bundle.
The official relay, App Store flags and public MCP tools are unchanged.

## Local evidence

- [Pages deployment tests](../../../infra/cloudflare/drel-deploy/README.md) cover
  mock OAuth, state, revocation, multiple accounts and partial installations.
  The uploaded modules ran in workerd. Chromium followed the simulated
  callback at 390 and 1280 px, and ZXing decoded the resulting QR code.
  Live Cloudflare consent, scope selection and propagation remain unverified.

- In `infra/cloudflare/drel-private`, run `npm ci`, `FULL_WAIT=1 npm test`
  and `npm run check`. All five workerd tests passed, including the full
  60-second timeout. Wrangler dry-run reported one Durable Object binding.
  The tests cover ticket replay, encrypted delivery, device isolation, invalid
  paths, file limits, digest/signature verification, replacement, notification
  failure with identical retry, version conflicts, re-pairing and revocation.
- A 404 px Chromium run used the OAuth template's workerd modules and the
  local managed relay. After a simulated routing failure and ticket
  replacement, two new QR codes required one OAuth finish request in total.
  ZXing decoded both. Simulated Apple responses of 503 then 200 exercised
  the retry button and left one unchanged signed release in the catalog.
  The downloaded package and HTML matched their SHA-256 descriptors.
  In an offline browser, the checklist supported checking all four items
  and resetting them with zero network requests.
- From the repository root, `node tools/test-private-relay.mjs` uses the
  official managed relay implementation with generated keys and a simulated
  Apple transport. The sample two-file release used 921 bytes of JSON to
  the relay, 1,126 bytes to Apple and a 69-byte relay response. Counts exclude
  headers, TLS, registration, retries and download traffic. These are sample
  sizes, not billing estimates.
- `DREL_TEST_FIXTURE=/tmp/release.json node tools/test-private-relay.mjs`
  exports a synthetic release for the Swift interoperability test. The fixture
  in `DrelTests/PrivateOfflineBundleTests.swift` came from this command.
  The three import tests and the release test passed in an isolated Swift 6.2.3
  Linux package using WebBridgeKit model, validation and installation sources,
  Apple Swift Crypto 3.12.3 in place of CryptoKit, and FoundationNetworking.
  The release test reads the installed HTML and JavaScript, then confirms
  that modified JavaScript fails stale-package verification.
- A local Chromium check decoded the rendered pairing image with ZXing,
  compared the link and signing key with the Worker descriptor, simulated
  registration, and used the displayed configuration with the MCP TypeScript
  SDK 1.32.3 to initialize, list tools, publish a bundle and list apps.
  Both English desktop and Chinese mobile deployment instructions were checked.

## Remaining device checks

The local checks do not exercise production provisioning, the iOS UI or Apple delivery.
Use an isolated Cloudflare account and a signed Drel build that includes this change.

1. Deploy the template, set the owner secret and open the Worker over HTTPS.
2. Scan once in custom push settings. Check the hostname and key identifier.
   Cancel and verify that neither service changed. Confirm the same unexpired
   ticket and check that the private channel and catalog are active.
3. Try the built-in checklist from the paired page. Confirm installation on
   the phone, then open it in airplane mode and complete all four items.
   Reconnect and import the displayed MCP configuration into a trusted client. Publish
   the sample in the [template guide](../../../infra/cloudflare/drel-private/README.md).
4. Tap the notification, approve installation, then relaunch from the app
   center in airplane mode. Confirm that the button works.
5. Publish a higher version after reconnecting. Verify approval and updated
   offline content. Re-pair to rotate credentials. Back up the source before
   testing removal, which deletes the remote catalog and bundles for this device.
