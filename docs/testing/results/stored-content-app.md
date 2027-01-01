# Stored content in the app — verification

The phone's side of ADR-0008: a notification that carries `contentRef`
opens from the gateway, is checked against the reference, kept, and opens
offline afterwards.

## Reproduce

```sh
# unit tests (needs a booted simulator or any iOS Simulator destination)
xcodebuild test -workspace Drel.xcworkspace -scheme Drel -sdk iphonesimulator \
  -destination 'platform=iOS Simulator,name=iPhone 15' -only-testing:DrelTests/DrelStoredContentTests

# end to end on a booted simulator: a real Go relay on this Mac, four
# notifications, a UI journey
bash tools/verify-drel-stored-content-simulator.sh <udid>
```

## Unit tests (2026-12-31)

`DrelTests/DrelStoredContentTests`, 13 tests, 0 failures, run on the
simulator (iPhone 15 / iOS 18.3) with default signing.

- The reference of a decrypted notification (`contentRef` object) becomes
  the string the payload mapper keeps, and
  `NotificationPayloadMapper.makePayload` carries it into
  `MessagePayload.userInfo`; the stored message gives the same reference
  back, and its fetch path is built from the id. A malformed reference —
  wrong id shape, unknown kind, short digest, non-numeric size, missing id —
  is ignored and the payload is left as it was.
- `DrelTests/Fixtures/stored-content-vector.json` is an envelope sealed by
  the Cloudflare gateway's own `seal` (`infra/cloudflare/drel-private/src/
  envelope.js`) with a throwaway key generated for that file: the app opens
  it with the phone-side routine and gets the plaintext byte for byte, and
  the reference's `bytes` and `sha256` match. The same test file seals with
  a routine written from the contract and checks: another key gets
  `decryptionFailed`; another id, kind or length is `mismatch`; an envelope
  past its `expiresAt` is `expired`; garbage is `invalidEnvelope`. Other
  text of the same length — sealed again to the same key and id, so it opens
  and decodes — is `mismatch` on the digest alone.
- Five mutations of `DrelStoredContent.swift` each turn one test red: the
  digest check skipped (the same-length case above: "did not throw an
  error"), a symlink entry let through (`unsafePath("link.html")` expected),
  a `flattening` that returns its input (the reference never reaches the
  payload), `prune` that drops nothing and a limit that is not enforced
  (the deleted message's text and package stay; the oldest content stays
  one byte over). Restored, the 13 pass again.
- The store keeps a markdown document under Application Support and a new
  store over the same directory serves it; a record that no longer matches
  the reference is not served; `remove` drops it. A package is unpacked
  into its own directory (`index.html`, `assets/app.js`, a directory entry,
  `style.css`), its record and directory are the only two entries left — no
  zip is kept — and a new store serves it with the right entry.
- The store follows its messages: with two texts and a package kept,
  `prune(keeping:)` for one id leaves that one and drops the other text and
  the package's record and files. Past a total limit the oldest goes first:
  with room for both both stay; one byte short, the record dated 1970 goes
  and the newer one stays. The limit is 256 MiB by default. The app wires
  this to the message store at launch (`followMessages`): every store change
  prunes what no message references.
- The page of a package (`StoredContentPageViewController`) loads from the
  unpacked directory with the package's own resources: a zip whose
  `assets/style.css` paints the body and sets a 40 px margin shows
  `rgb(18, 52, 86)` and `40px`. The test waits for that value —
  `document.body` exists before the stylesheet has arrived, and a computed
  style read then is the unstyled one.
- Package rules, each refused before any byte is written: `run.exe` and a
  file without extension (`disallowedEntry`), a symlink entry, `../escape`,
  an absolute path, `a//b`, `a\b`, `a/../b` (`unsafePath` — or the zip
  writer refuses the path, which the test counts the same way), 257 entries
  (`tooManyEntries`), an empty archive and non-zip bytes (`notZip`), and
  a package over the byte limit (`tooLarge`). The path and entry rules are
  checked directly too.
- The loader against a `URLProtocol` stand-in for the gateway: a 200 with
  the sealed envelope becomes the markdown content, and the request went to
  `https://<server>/api/v1/content/<id>?reader=<token>`; a second load is
  served from the cache while the stand-in refuses every connection; 401 is
  `unauthorized`, 404 `gone`, 500 `invalidContent`, a connection error
  `offline`, a wrong id or a short body or another key `invalidContent`;
  with no configuration no request is made at all (`noGateway`).
- The gateway comes from the configuration: none without one; with a
  43-character `readerToken` the server and token are returned, and the
  token survives save/load; a token of the wrong shape is not one.

## End to end on the simulator (2026-12-31)

`DD=/tmp/wbk-dd-content bash tools/verify-drel-stored-content-simulator.sh <udid>`
on the same simulator: **16 passed, 0 failed**; report and screenshots under
`build/reports/stored-content-e2e/20261231-170613/`. The relay is the real Go
binary of `Server/native` built by the script, on `127.0.0.1:18090`, with a
throwaway APNs key that only satisfies `/health` — it never contacts Apple,
and the gate checks its log has no APNs send.

What the script does before the UI test runs:

- It pairs the simulator as if it were the phone: generates an X25519
  identity, registers it with the relay (`POST /self-hosted/pairings` →
  `/self-hosted/register`) and receives a 43-character reader token; the
  configuration with that token, the private key and the selected channel
  go into the app's defaults with `defaults import` (checked: the key is
  stored as data). The pairing journey through the UI is covered by
  `VerifyFixesTests`, not here.
- It stores four pieces of content with `POST /self-hosted/content`: a 5 KB
  markdown report, an HTML page, a zip package (`index.html` +
  `assets/style.css`), and a second markdown text that is not opened until
  the relay is down. The four notifications it writes to the seed file carry
  title, body and `contentRef` only.
- It clears the simulator pasteboard — the marker of a previous run would
  otherwise stop the relay on the first poll.

What is simulated: the notification hop. `xcodebuild test` reinstalls the
app, and a reinstalled app does not get `simctl push` in the foreground, so
the app is launched with `--seed-stored-content-inbox=<seed file>` (DEBUG,
UI testing only) and stores the four notifications through the same
`makeMessagePayload` + `MessageEngine.receive` path `willPresent` uses. The
hop not exercised here is the one from Apple to `willPresent`.

`SuperAppUITests/StoredContentUITests.testMarkdownHtmlPackageAndOfflineStates`
(86.5 s), one journey; the test writes markers to the pasteboard and the
script stops and restarts the relay on them, each change confirmed by the
test against `/health` before it goes on. Three states are also captured in
dark mode (the test switches the device appearance and back):

| Step | Relay | What is checked | Screenshot |
| --- | --- | --- | --- |
| Open「网页 E2E B」 | up | the HTML content renders in the detail page's web view (`HTML-BODY-E2E-B`) | `02-html` |
| Open「应用包 E2E C」 | up | the card says「已下载到本机，可以离线打开。」; the button opens the package page, which shows `PACKAGE-BODY-E2E-C` with the package's own stylesheet (green page) | `03-package-card`, `03b-package-card-dark`, `04-package-page` |
| Open「周报 E2E A」 | up | the 5 KB markdown report renders (`MARKDOWN-BODY-E2E-A`) | `05-markdown`, `05b-markdown-dark` |
| Relay stopped, open「周报 E2E D」 | **down** | never fetched: the card says「需要联网查看：这条内容还没有下载到本机。」with a retry button | `06-offline`, `06b-offline-dark` |
| Relay started, tap retry | up | the content renders (`MARKDOWN-BODY-E2E-D`) | `07-retried` |
| Relay stopped, open「周报 E2E A」 again | **down** | opened from the cache under Application Support (`MARKDOWN-BODY-E2E-A`) | `08-cached-offline` |

Two runs before the green one failed for reasons in the test and the script,
not the feature — recorded so they are not rediscovered: the marker the
previous run left on the pasteboard stopped the relay before the test began
(`4 passed, 8 failed`, zero fetches in the relay log), and the last step
looked for a read message on the inbox's「未读」segment, which is where the
inbox always opens and which is empty once everything is read.

**Not verified:** a real phone — APNs delivering a notification that
carries `contentRef`, the app fetching from a deployed gateway (Cloudflare or
Go) outside this Mac, and the 409 a phone paired before the Go relay issued
reader tokens gets until it pairs again.
