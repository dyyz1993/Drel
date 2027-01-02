# Changelog

All notable changes to Drel are recorded here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and Drel uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html) for
the marketing version plus a monotonically increasing build number for the
bundle version.

Each release line carries three pieces of evidence:

- **Scope** — which surface the change belongs to (`App`, `Gateway`, `Push`,
  `Bridge`, `Website`, `Server`).
- **Verified** — how the change was checked (`physical-device`, `simulator`,
  `server-test`, `manual`, `none`).
- **Evidence** — a link to the verification record under
  `docs/testing/results/` or `docs/release/`.

## [Unreleased]

### Added

- The channel menu at the top right of the home screen has a "扫码添加服务器"
  entry under the channels. It scans a Drel server's configuration code —
  without a camera, or with the camera permission refused, it asks for the
  code to be pasted, as the settings page does — asks the same confirmation
  before a private gateway is trusted, and then switches the card to the
  server that was just paired. Until now only a gateway pairing switched the
  channel; a relay paired without one told the user to go and find it in the
  channel list. The pairing flow is one piece of code shared with the
  self-hosted settings page. The switch is announced also when the server
  was paired before and removed since: its selection stays in the store
  while the card shows the official channel, and a switch that skipped the
  already-selected channel left the card there.
  — Scope: `App` — Verified: `simulator` —
  Evidence: [scan entry on the home screen](docs/testing/results/home-scan-server-entry.md)

### Fixed

- A stored content that is still downloading is no longer lost when the
  message is closed. The detail screen cancelled the download with itself, so
  on a slow link — where a 22 KB Markdown is 29 KB on the wire and takes
  longer than a user waits — opening the message again started the download
  over and it never finished (seen on 2027-01-01: an iPhone 13 made three
  attempts in thirty seconds, the first two cancelled by the app seven and
  two seconds in). The download now belongs to the loader: a screen opened
  while it is under way joins it, it goes on after the first screen is
  closed, and what it fetched is kept for the next time.
  — Scope: `App` — Verified: `simulator` —
  Evidence: [stored content download](docs/testing/results/stored-content-download-resume.md)

- The website's visit counter records page views. The beacon the site installs
  by hand carried the token of the drel.app zone's "Automatic setup" Web
  Analytics site, which the cross-origin endpoint a manually installed beacon
  reports to does not accept: no page view was recorded from 2026-10-27 on,
  and every page load logged a refused request. The token now comes from a
  "JS Snippet" site for drel.app.
  — Scope: `Website` — Verified: `manual` —
  Evidence: [Web Analytics token](docs/testing/results/site-web-analytics-token.md)

- A page can call an API that takes its arguments in the query string again.
  `authorization.fetch` refused every path with a `?` as "path outside
  declaration", so a VOT page could not list files or read events (it sent
  each parameter in a request header of its own to get around it; #122). The
  rule was there to keep credentials out of URLs, which reach server and proxy
  logs, and still does: the part before `?` is checked against the declared
  prefix, now also once percent-decoded (an encoded `..`, an encoded empty
  segment, a backslash or a control character is refused, which the old rule
  let through), and the query may carry ordinary arguments but not a parameter
  named like a token, a secret, a password or Drel's device key, under any of
  its percent-encoded spellings.
  — Scope: `App` — Verified: `simulator` —
  Evidence: [authorized path with a query](docs/testing/results/oauth-authorized-path-query.md)

## [1.5.11] — 2027-01-01

### Added

- The "where it goes" figure is now a click-to-play animation instead of a
  sequence diagram: one row of stations (your script or your AI assistant →
  your Worker → Apple → your iPhone), a token tag that Drel hands the Worker
  and that rides with the message to Apple, and a second journey for
  publishing an app through MCP and downloading it from the Worker. Drel sits
  below the Worker, marked "issues tokens only". The self-hosted page shows
  it under the one-click button in English and Chinese; the Worker's own
  pairing page shows it below the pairing form from the two files the Worker
  carries; the pairing page after the authorization loads the site's copy.
  The developer-facing key-and-trust diagram ("Where every key lives") is
  redrawn for the private Cloudflare gateway.
  — Scope: `Website` — Verified: `server-test` —
  Evidence: [private push verification](docs/testing/results/private-cloudflare-push.md)

- A private Cloudflare gateway delivers to Apple itself. The official API
  hands it the hourly APNs provider token (`GET /managed-push/apns-token`,
  minted once per 50 minutes for the whole fleet); the gateway seals the
  message in the owner's Worker, keeps the device token there, and sends the
  envelope straight to APNs. A message, a recipient or a device token no
  longer reaches `api.drel.app`. Gateways deployed before this keep
  forwarding through the official relay; `DREL_MANAGED_RELAY=1` asks for
  that on purpose (ADR-0007). The Go relay takes the same route with
  `DREL_APNS_TOKEN_URL` set and no `.p8` on the host; its `/health` now
  says `apnsDelivery: "token"` or `"key"`.
  — Scope: `Gateway, Server, Website` — Verified: `server-test` —
  Evidence: [private push verification](docs/testing/results/private-cloudflare-push.md)

- A private Cloudflare gateway stores long push content. `POST /push` takes
  an optional `content` — a markdown text, an HTML document or a zip
  package — seals it to the phone's key, keeps the envelope in the gateway
  and delivers a notification whose payload carries a `contentRef` instead
  of the text; the phone will fetch `GET /api/v1/content/{id}` with the
  pairing's reader token when the message is opened (ADR-0008). A sender
  who seals the notification themselves stores the content first with
  `POST /self-hosted/content`. One content is at most 8 MiB by default and
  the gateway keeps at most 200 MiB; retention and both limits are settings
  (`DREL_CONTENT_*`). Deleting a pairing deletes its content, and a
  notification Apple refuses takes its content with it. The official
  channel continues to support short notifications only.
  — Scope: `Gateway` — Verified: `server-test` —
  Evidence: [private push verification](docs/testing/results/private-cloudflare-push.md)

- The Go relay stores long push content under the same contract. `POST /push`
  takes `content` or a `contentRef` this device owns, `POST /self-hosted/content`
  stores for a sender who seals the notification themselves, and
  `GET /api/v1/content/{id}?reader=` serves the sealed envelope. The reader
  token is issued with each registration; a phone paired before this release
  has none, and a push with content for it is refused with `409` until it
  pairs again. Limits and retention are `DREL_CONTENT_*` settings (64 MiB per
  content, 1 GiB in all, 30 days until fetched, 7 days after); the envelopes
  live under `DREL_DATA_DIR/content` and survive a restart. `serverVersion`
  is `2026.12.31-go-stored-content`.
  — Scope: `Server` — Verified: `server-test` —
  Evidence: [private push verification](docs/testing/results/private-cloudflare-push.md)

- The app opens stored content. A message that carries a `contentRef` keeps
  the reference with it; opening it fetches `GET /api/v1/content/{id}?reader=…`
  from the configured self-hosted gateway with this phone's reader token
  (kept in the configuration since the Go relay issues it with the
  registration; riding in the catalog path for a Cloudflare private
  gateway), opens the envelope with the phone's key, checks the id, kind,
  length and SHA-256 against what the notification announced, and keeps the
  result under Application Support, so the message opens offline from then
  on. Markdown and HTML render in the detail page's web view; a package is
  unpacked into its own directory under the rules a published offline app
  follows — at most 256 entries and 64 MiB, no absolute paths, `..` or
  symlinks, the catalog's file types — and opens from there behind a button,
  with no bridge to the app. A message that cannot be fetched yet says it
  needs a connection and offers to retry; one the gateway no longer has says
  so. What the phone keeps follows its messages: a deleted message takes its
  content with it, and at most 256 MiB are kept, the oldest first.
  — Scope: `App` — Verified: `simulator` —
  Evidence: [stored content in the app](docs/testing/results/stored-content-app.md)

### Fixed

- The browser diagnostic overlay is compiled only in Debug builds. The
  archive and export checks now reject the overlay and stored-content test
  seed in distribution binaries.
  — Scope: `App, Bridge` — Verified: `manual` —
  Evidence: [docs/release/1.5.11/verification-189.md](docs/release/1.5.11/verification-189.md)

- The Store build now observes inbox deletions so the local copy of stored
  content can be removed when the last reference is deleted. Downloads
  stop when the response exceeds the limit.
  — Scope: `App` — Verified: `simulator` —
  Evidence: [Store and simulator checks](docs/release/1.5.11/verification-189.md)

- Message updates and withdrawals stay in their source channel. Deleting
  a group now targets the messages selected when the dialog opened.
  — Scope: `App, Push` — Verified: `simulator` —
  Evidence: [integration verification](docs/verification/architecture-refactor-mac.md)

- Choosing the second story of the "where it goes" figure left the highlight
  on the first tab: the stage changed, and the selected tab — which the
  highlight is drawn from — did not. It is set with the story now. The
  self-hosted page and the one-click callback page take the fix with the
  site; a gateway's own pairing page carries the copy it was deployed with
  and takes it at its next deployment. A browser check
  (`tools/verify-site-flow.mjs`) chooses every story, returns to the first
  and switches the language, and reads which tab is selected and which one
  is highlighted.
  — Scope: `Website` — Verified: `server-test` —
  Evidence: [private push verification](docs/testing/results/private-cloudflare-push.md)

- The private Cloudflare gateway's wrangler build, broken since the
  click-to-play figure landed: the command copies the figure's script and
  stylesheet from the site, and went two directories up from the template
  instead of three, so `wrangler dev`, `wrangler deploy` and the Deploy
  button stopped at the copy. Nothing in CI ran the build; the gateway's own
  tests now run in the Repository Conventions job together with a test that
  runs the build from the template directory and checks both files arrive.
  — Scope: `Gateway` — Verified: `server-test` —
  Evidence: [private push verification](docs/testing/results/private-cloudflare-push.md)

- The two simulator suites no longer run on every pull request: they are
  opt-in with the `ui-tests` label and still run on main. On 2026-12-31 the
  suites of three pull requests held it for hours while those checks — a
  few minutes of work each — waited 75 minutes and more; a job cancelled
  while queued cannot be re-run on its own, so the only way through was to
  cancel whole runs.
  — Scope: `CI` — Verified: `none` —
  Evidence: [the workflow](.github/workflows/ci.yml)

- The one-click Cloudflare deployment fixes the two faults that stopped it on
  2026-12-30 and names the cause of any failure. The Pages Function sent
  `redirect: "error"`, which the production runtime refuses without a
  compatibility flag, so the token exchange threw before any request left;
  it now sends `redirect: "manual"` and needs no flag. A refusal whose body is
  not JSON reads as the missing permission instead of "cannot confirm the
  result", and any other fault is logged with the stage it stopped at. The
  route itself now runs in workerd with the production settings in the
  Repository Conventions job, where it had only ever run under Node. The
  deploy README records which OAuth scope uploads a Worker
  (`workers-scripts.write`) and how to register it, since the console's
  picker does not list it.
  — Scope: `Website, Server` — Verified: `server-test` —
  Evidence: [private push verification](docs/testing/results/private-cloudflare-push.md)

- The Worker deploy workflow compares the live `/health` version with the
  `DREL_EDGE_VERSION` of the commit it deploys instead of a literal that had
  stayed at its 2026-12-25 value; since #197 every deploy had succeeded and
  then failed this check before its route checks ran. The version is bumped
  to `2027.01.01-approval-id`, which also records that the approval-ID fix
  (request IDs are percent-decoded on every approval route) is live.
  — Scope: `Server` — Verified: `server-test` —
  Evidence: [edge version check](docs/testing/results/edge-version-check.md)

- Seven site pages that carried no icon link (`/launch/`, `/docs/zh/`, the
  lab page and four test pages) declare the site icon, so a browser stops
  asking for a `/favicon.ico` that does not exist, and the Chinese developer
  guide states the current release status instead of calling 1.5.5 "in
  review". A browser check (`tools/verify-site-pages.mjs`) now reads the
  Bridge API reference, the offline packages reference, the self-hosted
  guide and the docs index pages on the built site in the Repository
  Conventions job: each must mount without a load error, a console error or
  horizontal overflow at 390 and 1280, the Bridge search must narrow its
  catalog and the language toggle must translate the stored-content guide.
  — Scope: `Website, CI` — Verified: `manual` —
  Evidence: [site reference pages](docs/testing/results/site-reference-pages.md)

## [1.5.10] — 2026-12-30

### Added

- One QR confirmation connects a private Cloudflare push channel and signed app
  gateway. A device-scoped MCP tool publishes offline HTML bundles for installation
  after confirmation on iPhone. The pairing page can retry on the original
  gateway and publish a sample offline checklist without an AI client.
  — Scope: `App, Gateway, Push, Server, Website` — Verified: `server-test` —
  Evidence: [private offline app verification](docs/testing/results/private-offline-apps.md)

- Private Cloudflare push deployment, QR pairing and encrypted APNs forwarding.
  Private gateways can pull delivery receipts or wait up to 60 seconds.
  The official receipt trial is off by default and allows 30 reads per device per UTC day when enabled.
  — Scope: `App, Push, Server, Website` — Verified: `server-test` —
  Evidence: [private push verification](docs/testing/results/private-cloudflare-push.md)

## [1.5.9] — 2026-12-05

### Added

- Screenshot annotation editor v2 with numbered notes, 10-colour markers,
  glass dock and brush mosaic (build 186): tapping the screenshot places a
  compact 24 pt colour-coded number (①…⑩, each with its own colour) and opens
  a top note bar with focus; holding the number button opens a slide-to-pick
  column of placed numbers with haptics and scrolls the chosen marker into
  view; the bottom glass dock holds grip (fold or drag-park left), number,
  brush, frame, brush-mosaic (with glyph picker), text and a solid green「完成」
  confirm button; zoomed-in black bands (28 pt left/right, 134 pt top below
  the top pills; 0 pt locked at 100 %) let corners be worked on without
  marks drifting on scroll/zoom; `captureScreenshot` gains `notes` (`both` /
  `image` / `separate` / `none`) and returns `notes`, `merged` (Retina-scale
  composed image with 22 pt spaced colour-matched badges), and `original`
  (WebBridgeKit 1.5.13 `ef8e9da`, framework #36/#37; Drel #123). — Scope:
  `App, Bridge, Website` — Verified: `simulator` —
  Evidence: [docs/release/1.5.9/verification-186.md](docs/release/1.5.9/verification-186.md)
- Annotation marks are visible while editing (build 185): the marks were
  drawn on the canvas view's own layer, beneath the scroll view's opaque
  screenshot, so the user annotated blind and saw frames, strokes and text
  only in the sent picture (found on an iPhone 13 running build 184). They
  now draw on a transparent, touch-through overlay above the scroll view
  (Drel #114). — Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.9/verification-185.md](docs/release/1.5.9/verification-185.md)

- Screenshot feedback now captures the phone screen as the user sees it
  (build 184): `captureScreenshot` gains `scope: "screen" | "page"` — the
  lab's 截图标注 card opts into `screen`, which renders the host app's whole
  interface (every window of the active scene, native resolution, without
  the system status bar) instead of snapshotting the calling web view only.
  `page` stays the SDK default, so existing callers are unchanged
  (WebBridgeKit 1.5.10, framework #34; Drel #110, #111). — Scope:
  `App, Bridge` — Verified: `simulator` —
  Evidence: [docs/release/1.5.9/verification-184.md](docs/release/1.5.9/verification-184.md)
- The annotation editor is rebuilt around annotating a zoomed-in corner
  (build 184): the toolbar is now a floating pill the user drags anywhere (a
  drag moves it, a tap activates the touched control), the canvas fills the
  whole screen at minimum zoom and pinch-zooms to 8× with a 20 pt pan margin
  on every side so a zoomed region can be parked clear of the edges, a brush
  tool joins 马赛克 / 框选 / 文字 with a three-step width cycler (细 / 中 /
  粗), redo joins undo, text marks are edited in place with Enter inserting
  a line break and 完成 committing, and the rectangle defaults to a thinner
  2.5 pt line (Drel #110). — Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.9/verification-184.md](docs/release/1.5.9/verification-184.md)
- The SDK Lab page (2.3.2, deployment `273b4635`) carries the screen-scope
  capture hint, and the framework pin moves to WebBridgeKit 1.5.10
  (`d4c9110`) so Store builds compile the screen scope (Drel #111). —
  Scope: `Website` — Verified: `manual` —
  Evidence: [docs/release/1.5.9/verification-184.md](docs/release/1.5.9/verification-184.md)

- `bluetooth` is open in the SDK Lab (build 183). It answered「宿主未开放」
  although the framework's handler was complete: Drel's action allowlist
  never carried it. `Drel15Release` opts in with `DREL_183_BLUETOOTH` and
  the lab page gets a Bluetooth card — one tap reads the adapter state and
  scans for nearby low-energy devices, listed by signal strength; the scan
  stops when the card is left. The action scans and reports (`getState` /
  `startScan` / `stopScan`); it never connects to, pairs with or reads a
  peripheral. The Simulator has no Bluetooth hardware and the card says
  so. — Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.9/verification-183.md](docs/release/1.5.9/verification-183.md)
- Every SDK Lab interface states its preconditions (build 183): what has
  to be true before it can be tried — a real device, an iOS permission, a
  tap in the page, a registered app — in a yellow「使用前须知」notice above
  the device card and in the same words on the lab page, in the developer
  guide, the Bridge reference, the skill's `SKILL.md` and `skills.json`.
  One table (`SDKLabCatalog+Preconditions.swift`) is the source for all of
  them (23 interfaces; `runtime` and `getCapabilities` have none and say
  so); a CI check fails when a copy drifts. — Scope: `App` — Verified:
  `simulator` —
  Evidence: [docs/release/1.5.9/verification-183.md](docs/release/1.5.9/verification-183.md)
- Seven example apps for the SDK Lab interfaces that had none (build 183):
  触感节拍器, 找不同, 剪贴板中转, 图片压缩对比, 我在哪, 音量条 and 沉浸阅读 —
  single offline pages that open in the 80% draggable panel, each with the
  same shell: a description, the「使用前须知」rows copied from
  `preconditions.json`, and a live status line that explains a refusal, a
  cancel or a missing bridge. A gate fails when the registry, the disk and
  the catalogue disagree. — Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.9/verification-183.md](docs/release/1.5.9/verification-183.md)
- `SDKLabExperienceTests`, the「全量可体验」guard (build 183): it takes the
  interface list from the running app's directory and walks all 23 on the
  simulator — one launch each, directory → detail → primary control →
  answer — and fails an entry on `error`, `cancelled`, `not enabled`,
  `未开放`, `denied`, an answer that never comes (20 s) or an app link Drel
  refuses. It runs in CI's smoke job. A drag that starts inside the page is
  that page's own gesture, so each drag now starts on a stretch of the
  screen no web view covers; with that, the eight interfaces re-verified on
  the production page pass there (8/8). — Scope: `App` — Verified:
  `simulator` —
  Evidence: [docs/release/1.5.9/verification-183.md](docs/release/1.5.9/verification-183.md)
- The lab page, `preconditions.json` and the nine example pages are live
  on drel.app: 2.3.0 with `preconditions.json` and the example pages in
  deployment `9e021f05` (from `fc5a288`), then 2.3.1 in deployment
  `95405395` (from `db714af`); deployments `eec2901a` (from `8d5489a`) and
  `e95efeb8` (from `20d2cb9`) carry the `spot-the-bug` page fix and the
  example pages' 60 px top clearance. — Scope: `Website` — Verified:
  `manual` —
  Evidence: [docs/release/1.5.9/verification-183.md](docs/release/1.5.9/verification-183.md)
- A debug button on every one of the SDK Lab's 23 interfaces (build 182),
  shaped by what the interface does: `pickVideo` plays the picked video,
  `audioLevel` is a hold-to-record button with a live waveform, `sensors`
  starts on entry and draws three live curves, `captureScreenshot` shows the
  shot, `push` / `bark-push` / the approval endpoints send a real request
  with the device's own push key and show the status line and response body,
  `route` / `app-link` / `offline` open a registered app in Drel. The eight
  interfaces that had no button are covered. — Scope: `App` — Verified:
  `simulator` —
  Evidence: [docs/release/1.5.9/verification-182.md](docs/release/1.5.9/verification-182.md)
- The SDK Lab's example apps open in a draggable panel (build 180): an 80%
  sheet that can be dragged down to close or pushed up to full screen, with
  the same page kept across both. Every interface has a Lucide icon, and
  `docs/sdk-lab-coverage.md` lists for each interface its icon, unit tests,
  device button and example app, with the gaps called out. — Scope: `App` —
  Verified: `simulator` —
  Evidence: [docs/release/1.5.9/verification-180.md](docs/release/1.5.9/verification-180.md)
- 从首页移除 in the long-press app sheet (build 178). The sheet shows it
  only for apps that are on the home grid, asks for confirmation, and the
  app can be added back from the app center. Until now nothing could take a
  tile off the grid. — Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.9/verification-178.md](docs/release/1.5.9/verification-178.md)
- Screenshot capture with annotation: `captureScreenshot` takes a snapshot of
  the current web page in the WebKit process and hands it back as a
  short-lived `wbk-blob://` URL (never base64, nothing goes through the JS
  heap). With `edit: true` (the default) the user lands in a host annotation
  editor first — pinch to zoom, rectangle marks, text, undo — and can send
  with or without marking. Parameters: `edit`, `format` (`webp` default, or
  `jpeg` / `png`), `quality` (1.0 = lossless with webp), `maxDimension`
  (0 = original). WebP is encoded on device with libwebp (+347 KB arm64
  Release) because iOS cannot write WebP with ImageIO; on real UI screenshots
  the lossless WebP is about a quarter of the PNG size. The action is a
  grant-based capability (`fileExport`): the branded consent panel comes
  first, it is revocable, and it sits behind the user-gesture gate. Drel
  uploads nothing — the page fetches the blob and uses its own channel, so a
  chat can look at what the user marked. — Scope: `Bridge` — Verified:
  `simulator` —
  Evidence: [docs/release/1.5.9/verification-174.md](docs/release/1.5.9/verification-174.md)
- The SDK Lab lists `captureScreenshot` with its parameter form and a device
  demo, so the whole flow can be tried from the app. — Scope: `App` —
  Verified: `simulator` —
  Evidence: [docs/release/1.5.9/verification-174.md](docs/release/1.5.9/verification-174.md)
- A 调用 button on every SDK Lab interface a page can exercise (build 177).
  Only 6 of the catalogue's entries had one; `pickImage`, `pickVideo`,
  `getLocation`, `share`, `fullscreen`, `clipboard`, `addToHomeScreen` and
  `getCapabilities` were documentation-only pages, and `runtime` could not be
  read at all. `runtime` reads `window.DrelRuntime` from the lab page (a page
  global, not a bridge action); the eight interfaces that are not a
  page-initiated call (server endpoints, host protocols, external links, the
  multi-step web-preview flow) now say on their page what triggers them
  instead of looking like a button is missing. 15 of 23 entries have a
  button; a unit test fails any entry with neither a button nor an
  explanation. — Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.9/verification-177.md](docs/release/1.5.9/verification-177.md)
- Mosaic in the annotation editor (build 175). A screenshot taken for
  feedback often has things that must be hidden — keys, phone numbers, chat
  content — so the editor gains a 马赛克 tool: drag a region as with 框选, the
  region is pixelated while dragging. It is a real redaction, not
  pixelation alone: the region is downsampled (one block per pixel, which
  averages every source pixel in the block) and scaled back up into hard
  blocks, so no source pixel survives as itself; the tile covers every pixel
  the mark touches, so an edge that falls between pixels leaves no hairline
  of the original. — Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.9/verification-175.md](docs/release/1.5.9/verification-175.md)

### Fixed

- Messages that pile up while the app is closed keep the time each push
  arrived (build 187, from user feedback on build 186): pushes recorded by
  the notification extension and imported when the app opens — and banners
  tapped long after delivery — were all stamped with the time of the import,
  so an hour-old batch showed "now" and sorted above newer messages. The
  extension record now carries `wbkDeliveredAtMs` (one millisecond reading
  shared with the record's file name, written after the custom keys), the
  live paths pass `UNNotification.date`, and the mapper hands the delivery
  time to the engine through the existing `MessagePayload.createdAt`
  (WebBridgeKit `ce453a3`, framework #38). A replayed push's `ttl` now counts
  from its arrival. — Scope: `App` — Verified: `simulator` — Evidence:
  [docs/release/1.5.9/verification-187.md](docs/release/1.5.9/verification-187.md)
- The screenshot annotation editor (build 186, from user feedback on build
  185): ① the tool
  bar is now a **floating ball** — a brand-gradient ball that shows the
  current tool, draggable anywhere, one tap folds the tool row away and
  back — with the tools in a single row beside it; ② the floating surface
  is vivid (brand-tinted in dark mode with a glowing hairline; the ball and
  发送 use the full-strength brand gradient in both appearances) and the
  backdrop is brand-tinted; ③ back, undo, redo, clear and send moved to a
  fixed top bar, undo / redo now the bold U-turn arrows (the straight arrows
  read as navigation); ④ the text tool is labelled 文字, not a glyph, and
  text marks are plain glyphs with a thin halo — the tinted backing box is
  gone; ⑤ 框选 uses the dashed-rectangle symbol and 马赛克 a drawn pixel
  grid (the layout-grid glyph looked like a dashboard). Also fixed here:
  the text editor lifts above the keyboard when tapped in the lower half
  (FR-20261207-01 — 完成 was under the keyboard). Second round of feedback
  (build 185): the 找不同 example now captures the whole interface — its
  button called `captureScreenshot` without `scope: "screen"`, so the half
  sheet's own page came back as a cropped, zoomed-in picture; zoom 1 shows
  the whole picture (the canvas filled the canvas — aspect-fill — so any
  picture not shaped like the screen came up cropped with no way back to
  100 %); and once zoomed in, every side can be dragged clear of the top bar,
  the floating unit and the home indicator (the flat 20 pt margin left the
  bottom-right corner under the unit, and it "bounced back"). — Scope: `App`,
  `Website` —
  Verified: `simulator` — `DrelTests/ScreenshotAnnotationTests` 26/26 and
  `DrelUITests/ScreenshotAnnotationEditorTests` 8/8 (two new: the ball
  folds/unfolds in place, the text tool is labelled 文字; three new for
  zoom 1 / margins, the aspect-fill bad sample red ×3); the example page
  passes `verify-drel-site.py`; not yet on a device — Evidence:
  [docs/release/1.5.9/verification-186.md](docs/release/1.5.9/verification-186.md)
- `getCapabilities` did not report `bluetooth` (build 186, WebBridgeKit 1.5.11, framework
  #35). The handler is registered and capability-backed, but the action sat in
  neither `HTMLAppControlledAction` nor `mediaActions`, so `actions.bluetooth`
  was missing — found on an iPhone 13 running build 185: the Bluetooth card
  scanned 25 devices while 能力查询 listed 15 actions without it. A page that
  gates its UI on the snapshot would hide the feature. Drel moves the pin from
  `d4c9110` to `26096d4`. — Scope: `Bridge` — Verified: `simulator` —
  `CoreTests/WebJavaScriptBridgeHostOwnedPageTests` 14/14, bad sample 4 red;
  not yet on a device — Evidence: [docs/release/1.5.9/verification-186.md](docs/release/1.5.9/verification-186.md)
- The SDK lab page (drel.app/lab/v1, 2.3.4): 「复制坐标」 wrote the fix to the
  clipboard without a word (found on an iPhone 13 running build 185 — the
  card looked identical after the tap, unlike 「复制出参」 which says
  已复制出参). It now waits for the write and says 已复制坐标. In the same
  page version the two approval entries gain 「创建示例审批」: until now the
  lab offered no way to create a real approval, so 查询审批状态 and 提交审批响应
  could only ever answer 404 for the sample `approval-42`. The button posts a
  pending native approval through `POST /push` and shows its requestId to paste
  into 入参. — Scope: `Website` — Verified: `server-test` — the page harness
  `tools/test-drel-lab-page.mjs` 34/34 (bad sample: 3 red) and
  `verify-drel-site.py` all checks passed; the approval button is still to be
  exercised on a device — Evidence: `docs/sdk-lab-checklist.md`
- `captureScreenshot` returned a picture with nine times the pixels of the
  visible area on a 3× screen (build 183; WebBridgeKit 1.5.9). The handler
  multiplied the view's bounds by the screen scale before handing them to
  `WKSnapshotConfiguration.snapshotWidth`, whose unit is points, and WebKit
  applied the scale again. Measured on an iPhone 15 simulator: a 393×600 pt
  panel came back as 3537×5400 — 19 MP, 566 KB lossless WebP, about 8.8 s
  to reach the page — and the 329×200 pt lab card as 2961×1800. The view's
  own points are passed through now, so the result is `bounds × scale`:
  1179×1800 and 987×600. `maxDimension` stays a pixel cap (393×852 pt at 3×
  capped at 1920 → 885×1920 px). Drel moves the pin from `53d52c6` to
  `5170e09`; no Drel source calls the renamed function. Framework PR #33
  (https://github.com/dyyz1993/WebBridgeKit-Framework/pull/33), Release
  1.5.9. — Scope: `Bridge` — Verified: `simulator` —
  Evidence: [docs/release/1.5.9/verification-183.md](docs/release/1.5.9/verification-183.md)
- The SDK Lab's own web view could not show a picture (build 183). It
  builds its own `WKWebViewConfiguration` and never registered the
  `wbk-blob` scheme handler, so the `captureScreenshot` and `pickImage`
  cards drew a grey box where the picture belonged while the dimensions
  and byte counts in the answer were right. It registers
  `WebBlobURLSchemeHandler` now — the handler type the example panel has
  had since #100. `SDKLabBridgeHostBlobTests` loads a staged picture into
  the lab's real web view; with the registration line removed it goes red
  (exit 65). — Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.9/verification-183.md](docs/release/1.5.9/verification-183.md)
- The `spot-the-bug` example never showed its picture (build 183). A
  capture answers with the picture's fields at the top level (`url`,
  `width`, `height`, `size`, `format`, `lossless`, `expiresAt`) — no
  `success`, no `data` wrapper; only a refusal is `{ success: false, … }`
  and a cancel `{ status: "cancelled" }`. The page read `result.data.url`,
  so every capture ended on「宿主没有返回图片。」. It reads both shapes now,
  the catalogue's `returns` text says where the fields are, and the page's
  test harness feeds the handler's real shape (it had fed a wrapped reply,
  which is how it stayed green over the bug): 64/64; the page as it was on
  `main` against the real shape → exit 1. The「标注：开」toggle in the
  same page's sticky bar wrapped onto two lines and keeps its natural
  width now. — Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.9/verification-183.md](docs/release/1.5.9/verification-183.md)
- The example panel kept the status bar in fullscreen, and could not be
  dragged away to close (build 183). The first came with #100's fullscreen
  switch; the second was never there — the example pages #100 added say
  「下滑可关闭」, but the panel's title-bar drag had only ever moved it
  between two detents (build 180). `prefersStatusBarHidden` reads the
  panel's `presentation`, but the panel asked UIKit about the status bar
  before `presentation` had its new value, so UIKit was told "shown" for
  the sheet and nothing asked again — before: page fullscreen, header
  gone, status bar still there. It asks once `presentation` changed, and
  again when the app comes back to the foreground. The header drag only
  moved the panel between the 80% line and full screen and clamped at the
  80% line — before, twice: `a drag down from a fresh sheet's header
  closed the panel: false`. Now a sheet dragged ≥ 120 pt past the 80% line,
  or let go moving down at ≥ 1400 pt/s there, closes through the same path
  as the button; a short drag springs back; a fullscreen panel dragged
  down only comes back to the sheet. The nine example pages also keep the
  top 60 px clear, where the host's「显示标题栏」button sat on the first
  character of the title. — Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.9/verification-183.md](docs/release/1.5.9/verification-183.md)
- On the lab page's `route` / `app-link` cards the route came from the
  parameters first, and the parameters name the default app: choosing
  another app sent it a route it does not declare, and Drel's manifest
  check refused the link every time — `HTML app launch route is invalid or
  expired` (build 183, lab page 2.3.1). The route now belongs to the
  selected app: the route the app declares itself always wins, the
  parameters' route is used only for the app they name and only when that
  app declares none, and a selected app with no route leaves the button
  disabled with「该应用没有声明路由」. Host validation is not touched. —
  Scope: `Website` — Verified: `manual` —
  Evidence: [docs/release/1.5.9/verification-183.md](docs/release/1.5.9/verification-183.md)
- `haptic` and `vibrate` ignored the arguments a page sends through the
  bridge (build 183; WebBridgeKit 1.5.8). `callNative('haptic', { style:
  'heavy' })` always ran a medium impact and `vibrate` a single default
  pulse: the handlers read `style` / `duration` from the top level while
  the bridge nests them under `params`. 1.5.8 reads both shapes, reads
  `duration` as whole milliseconds and caps it at 10 000 ms, and reports
  the duration that ran. Drel took the pin in #99 (`53d52c6`); build 183
  ships 1.5.9 (`5170e09`), which includes it. The lab's bluetooth icon is
  `bluetooth` instead of the `wifi` it borrowed, and
  `SDKLabHapticVibrateGateTests` drives the real bridge with the lab
  page's address. — Scope: `Bridge` — Verified: `simulator` —
  Evidence: [docs/release/1.5.9/verification-183.md](docs/release/1.5.9/verification-183.md)
- The example panel could not show a picture the page had just received,
  and ignored its own page's fullscreen switch (build 183, #100). The
  panel builds its own web-view configuration and registered no handler
  for `wbk-blob`, so a picture from `pickImage` / `captureScreenshot` could
  not be displayed; it also never answered `webBridgeKitFullscreenChanged`.
  Both fixed: the header goes away in fullscreen, with one edge control to
  bring it back, and the detent is remembered. The status bar was meant to
  go with the header and did not — see the #105 entry above. —
  Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.9/verification-183.md](docs/release/1.5.9/verification-183.md)
- SDK Lab buttons that did not do what they say (build 183; several were
  seen on an iPhone 13 running build 182, which is not a device pass of
  183): `maxDimension` left as the string `"0"` (now a number), 入参 /
  出参 printed `0.10000000000000001` for `0.1` (now the shortest text that
  parses back to the same value), `addToHomeScreen` had no effect in the
  lab (now a host card through the app's own two-step path), `fullscreen`
  had no visible effect (now the bars hide, 退出全屏 stays, everything is
  restored), `runtime` was sent as a bridge action (now read from
  `window.DrelRuntime`), the `offline` link passed the start URL as `route`
  — which Drel refuses every time (now the app's own start route; 13 of 13
  on the 2.3.0 page), and the location and clipboard cards rendered without
  a button (`el()` ignored `children`). — Scope: `App` — Verified:
  `simulator` —
  Evidence: [docs/release/1.5.9/verification-183.md](docs/release/1.5.9/verification-183.md)
- `drel://app` links from the lab page were cancelled by the web view's
  navigation policy, so 在 Drel 里打开 did nothing (build 182). The policy
  now hands a `drel://app` link to the system, which routes it back through
  Drel's own trusted-app check; other custom schemes are still cancelled.
  — Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.9/verification-182.md](docs/release/1.5.9/verification-182.md)
- The Worker answered the lab page's CORS preflight with 404, so 发送测试推送
  was stopped by the browser before it was sent (build 182). `OPTIONS` on the
  push and approval routes from `https://drel.app` now answers 204 with an
  exact allow-origin (no `*`); other origins get no CORS header.
  — Scope: `Worker` — Verified: `server-test` —
  Evidence: [docs/release/1.5.9/verification-182.md](docs/release/1.5.9/verification-182.md)
- A lab example opened in the new panel answered「这个页面要在 Drel 里打开才能
  读取陀螺仪」— while running inside Drel (build 181, found on a device
  running build 180). `window.BarkBridge` is not injected by the bridge
  object; the pooled configuration carries it as a document-start script and
  the lab's own page only worked because it defines the object inline. The
  example pages do not. The panel's web view now carries the framework's
  script. The first version of that fix (WebBridgeKit 1.5.4) re-entered
  the bridge pool's initializer and killed the app three seconds into every
  launch; 1.5.7 carries the corrected factory and no shipped build had
  1.5.4. — Scope: `App` — Verified: `manual` —
  Evidence: [docs/release/1.5.9/verification-181.md](docs/release/1.5.9/verification-181.md)
- The SDK Lab asked 允许一次 / 始终允许 on every grant-based action (build
  181). The lab page is the host's own page, so the panel was asking the
  user to trust Drel to Drel. WebBridgeKit 1.5.7 lets a host-owned document
  run grant-based actions without the panel; third-party pages still ask,
  and the user-gesture gate is unchanged. — Scope: `Bridge` — Verified:
  `manual` —
  Evidence: [docs/release/1.5.9/verification-181.md](docs/release/1.5.9/verification-181.md)
- Four lab icons were the nearest available because the framework did not
  ship the intended ones; WebBridgeKit 1.5.5 adds `map-pin`, `vibrate`,
  `hand` and `external-link` and the lab uses them (build 181). — Scope:
  `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.9/verification-181.md](docs/release/1.5.9/verification-181.md)
- `pickImage` and `pickVideo` still closed Drel in build 178 (build 179).
  Allowing the consent panel made the host ask iOS for the photo-library
  capability, and the Store build carries no photo-library usage string on
  purpose, so the system terminated the app (same TCC kill as 177, second
  trigger). Media picking only ever uses the system picker, which runs out of
  process and needs no photo permission; WebBridgeKit 1.5.3 stops asking
  PhotoKit for that capability. — Scope: `Bridge` — Verified: `manual` —
  Evidence: [docs/release/1.5.9/verification-179.md](docs/release/1.5.9/verification-179.md)
- 从首页移除 did nothing on a device in build 178 (build 179): the
  confirmation alert was presented while the app sheet was still animating
  out and UIKit dropped it, so the tile stayed. The alert now waits for the
  dismissal transition. — Scope: `App` — Verified: `manual` —
  Evidence: [docs/release/1.5.9/verification-179.md](docs/release/1.5.9/verification-179.md)
- `pickImage` and `pickVideo` closed Drel on the Store build after the user
  chose 允许一次 (build 178; found on an iPhone 13 running build 177, 3/3).
  The picker was created with a shared photo library, which makes iOS check
  for a photo-library usage description the Store build deliberately does
  not ship, and the system terminated the app (SIGKILL, TCC privacy
  violation). WebBridgeKit 1.5.2 creates the picker without a photo library;
  the system picker needs no photo permission. — Scope: `Bridge` —
  Verified: `simulator` —
  Evidence: [docs/release/1.5.9/verification-178.md](docs/release/1.5.9/verification-178.md)
- Five of the nine SDK Lab buttons build 177 added did not work on a device
  (build 178). `runtime` returned `{}` because the lab's own web view never
  installed the runtime contract; `share` failed with "text and url are
  required" although the catalogue listed both as optional; `addToHomeScreen`
  failed with "reason is required" although nothing prefilled the reason;
  `pickVideo` offered `1080p` / `720p` and the host only accepts `highest` /
  `p1080` / `p720`. Every required parameter of a button now has a default
  so the default tap is a valid call, boolean parameters are true/false
  pickers instead of text fields, and unit tests pin the options to the
  host's contracts. — Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.9/verification-178.md](docs/release/1.5.9/verification-178.md)
- `addToHomeScreen` called from the SDK Lab page added an unrelated app to
  the home grid (build 178): the page was matched to the first registered app
  on its origin, and `https://drel.app/lab/v1/` shares `drel.app` with a
  test app. A document now belongs to an app only under that app's start
  directory or a declared route, and the lab page belongs to no app. —
  Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.9/verification-178.md](docs/release/1.5.9/verification-178.md)
- `captureScreenshot` answered 403 "Action is not enabled by the host policy"
  on every call in builds 174 and 175 (build 176). The action was allowlisted
  in the wrong place: the insert ran before the managed-actions branch
  reassigned the allowlist, so it was overwritten at runtime. The string was
  in the binary and every gate was green; a real device caught it. The insert
  now sits after the assignment, and the action-policy gate asserts the
  order. — Scope: `App` — Verified: `manual` —
  Evidence: [docs/release/1.5.9/verification-176.md](docs/release/1.5.9/verification-176.md)
- The SDK Lab's call button could stay at "准备中…" after the online page
  had loaded: selecting an interface arms the page immediately, and when that
  ran before the page was ready the script was a no-op with nothing to
  replay it. The host now keeps the last call and replays it on the page's
  `ready` message (and after a retry). — Scope: `App` — Verified:
  `simulator` —
  Evidence: [docs/release/1.5.9/verification-174.md](docs/release/1.5.9/verification-174.md)
- The SDK Lab's form submitted every initial value as a string
  (`"edit":"true"`, `"quality":"1"`), which failed `captureScreenshot`'s
  validation with `INVALID_PARAMS`; looser handlers such as `sensors` had
  masked it. Initial values now keep the schema's JSON types. — Scope:
  `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.9/verification-174.md](docs/release/1.5.9/verification-174.md)

### Known issues

- Build 183 has no device verification (the phone was disconnected). Not
  verified on hardware: a real Bluetooth scan and the iOS Bluetooth
  prompt, the seven haptic styles feeling different, the example panel's
  drag-to-close thresholds (120 pt / 1400 pt/s were not tuned on a finger),
  how long a 1.5.9 screenshot takes to reach the page, and offline start
  with the network off. The lab page's 2.3.1 route fix (see Fixed) was not
  exercised in the app or on a simulator either — the page's own test
  harness only. The #104 and #105 fixes were checked on a simulator with a
  Debug build; 183 is the first build that carries them, and they have not
  been looked at in a released build.
- After a drag brings a fullscreen example panel back to the sheet, the
  page still believes it is fullscreen: the `fullscreen` contract has no
  host → page event (#105, tracked separately).
- In one UI run of the #105 build a fast synthetic fling on the header of
  a fullscreen panel did not move the panel, where the same gesture had
  before the fix. It is not evidence either way (the simulator was shared
  with a CI run at the time) and was being re-run.
- CI: the `main` runs for `fc5a288` through `8d5489a` were each cancelled
  by the next merge. For `20d2cb9`, `Build`, `SwiftLint`, `Repository
  Conventions` and `Release Purity` were green and `Drel Smoke Tests` —
  which runs `SDKLabExperienceTests` — was cancelled before it completed;
  the `10bfea8` run was cancelled to free the machine for the archive. No
  complete 23/23 run of the guard is on record; the interfaces were shown
  working in separate simulator runs.
- Builds 177 and 178: `pickImage` / `pickVideo` close the app after 允许一次
  (see Fixed); 178's 从首页移除 is a no-op. Build 179 carries both fixes;
  its device pass had not been run when these notes were written.
- Builds 174 and 175 could not call `captureScreenshot` at all (see Fixed);
  build 176 is the first build in which the action works.
- The annotation editor has rectangle, mosaic and text marks, zoom and undo
  (build 175; 174 shipped without the mosaic tool); no arrow tool, crop, or
  moving a placed text mark.
- Verified on hardware: the consent panels for `clipboard`, `getLocation`,
  `captureScreenshot`, `pickImage` and `pickVideo` (177); `runtime`, `share`,
  `addToHomeScreen` (now answering 当前应用未注册 on the lab page) and the
  true/false pickers (178); the annotation editor opening with 框选 /
  马赛克 / 文字 (177). Not verified on hardware: the mosaic drag, pinch zoom
  and text placement in the editor.

## [1.5.8] — 2026-12-04

### Added

- The SDK Lab ("SDK 体验室"): an app-level console for the SDK, opened from
  a card on the home screen and from My Apps. It lists every JS SDK and host
  interface with its inline TypeScript schema, the version that introduced it
  and whether this build supports it; a call runs from a schema-generated
  form, and each request, response and event appears as its own redacted,
  size-limited log entry (16 KB per payload by default, 4-64 KB adjustable)
  with separate copy buttons. Sensor examples open in the native half-screen
  host. The lab page and its two example apps are served from the website
  under `https://drel.app/lab/` (protocol version in the path), so they can be
  updated without an App release. — Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.8/verification-172.md](docs/release/1.5.8/verification-172.md)
- SDK feedback and the Skill index. The Lab posts its sanitized log to
  `POST https://api.drel.app/api/v1/sdk-feedback` with the paired official
  device key as a Bearer credential (at most 64 KB and 200 entries, 5 reports
  per device per hour). The Worker stores a SHA-256 of the key, redacts again
  and cuts every payload to 16 KB before writing to D1. The Lab also pulls
  the versioned Skill index from
  `https://drel.app/skills?v=<sdkVersion>|latest`, which the website serves
  as the static `skills.json` behind a rewrite. — Scope: `Server` —
  Verified: `server-test` —
  Evidence: [docs/release/1.5.8/verification-172.md](docs/release/1.5.8/verification-172.md)
- Web Preview SDK v1 (`docs/sdk/drel-web-preview.v1.js`). After one tap, a
  trusted web app can open a short-lived preview URL in a native half-screen
  sheet or a full-screen WebView, with a native close button, a back control
  and title-bar dragging between sheet and fullscreen, and reports `closed`,
  `failed` or `indeterminate` honestly. The preview uses its own ephemeral
  website data store and gets no Drel bridge; the grant URL is passed through
  unchanged and never logged. The pilot is bound to the gateway-verified VOT
  app identity; pages fall back to their own iframe when the host reports the
  capability unavailable. — Scope: `Bridge` — Verified: `physical-device` —
  Evidence: [docs/release/1.5.8/verification-172.md](docs/release/1.5.8/verification-172.md)
- Native media picking for trusted web apps: `pickImage` (the system photo
  picker for 1-9 images or the camera for one, with on-device downscaling and
  compression; location metadata stripped by default) and `pickVideo` (the
  system video picker for one video, exported on device to 1080p or 720p).
  The app must declare the `photoLibrary` / `camera` capability and hold the
  user's grant; the camera source also needs the iOS camera permission, whose
  purpose string now names both uses. Results are short-lived `wbk-blob://`
  URLs; Drel uploads nothing. Both actions are compiled in through
  `DREL_158_MEDIA_PICK`. — Scope: `Bridge` — Verified: `simulator` —
  Evidence: [docs/release/1.5.8/verification-172.md](docs/release/1.5.8/verification-172.md)
- Universal Links: `https://drel.app/launch` and `https://drel.app/launch/*`
  open Drel, on cold start and while running, and are converted to the
  existing `drel://app` / `drel://open` contract, so the trusted-app and OAuth
  boundaries are unchanged. The website now publishes
  `apple-app-site-association` for `drel.app`. — Scope: `App` — Verified:
  `manual` —
  Evidence: [docs/release/1.5.8/verification-172.md](docs/release/1.5.8/verification-172.md)

### Fixed

- A link whose exact origin is declared by a registered app now opens that
  app instead of a plain browser tab, with its route and query kept and the
  manifest route allowlist enforced. Push URLs, message links, the browser
  fallback and cold-start restores share one resolver, and a registered
  app's push keeps its route when the launch falls back. — Scope: `App` —
  Verified: `simulator` —
  Evidence: [docs/release/1.5.8/verification-172.md](docs/release/1.5.8/verification-172.md)
- Opening an app no longer risks a watchdog kill: when an app's manifest
  changes and the authorization snapshot is missing, the gateway
  authorization sync runs on a detached task instead of waiting up to 15
  seconds on the main actor. — Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.8/verification-172.md](docs/release/1.5.8/verification-172.md)
- One revoked grant produces one consent prompt: every browser entry point
  (default browser, deep links, explicit instances) shares one broker per
  context, scope and pairing, so concurrent renewals no longer stack prompts
  and later renewals rotate the same grant silently. — Scope: `App` —
  Verified: `physical-device` —
  Evidence: [docs/release/1.5.8/verification-172.md](docs/release/1.5.8/verification-172.md)
- Web pages that already pad their own bottom bar for the Home Indicator are
  no longer lifted a second time in immersive mode, so an in-page composer
  sits at the real safe-area edge. Ships with WebBridgeKit 1.4.6. — Scope:
  `App` — Verified: `physical-device` —
  Evidence: [docs/release/1.5.8/verification-172.md](docs/release/1.5.8/verification-172.md)
- Self-hosted gateways that serve offline packages from `file://` now have
  their CORS and preflight requirements documented. — Scope: `Gateway` —
  Verified: `manual` —
  Evidence: [docs/release/1.5.8/verification-172.md](docs/release/1.5.8/verification-172.md)
- The release gate derives the Store capability surface from the archived
  configuration's compilation conditions instead of a per-version list, and
  judges a tagged release against the tree it shipped from, so a capability
  opened behind a flag has to be declared in the release notes and the review
  notes. — Scope: `App` — Verified: `manual` —
  Evidence: [docs/release/1.5.8/verification-172.md](docs/release/1.5.8/verification-172.md)
- The SDK Lab's device demo in build 172. In the Store configuration the
  bundled demo page was deleted by the release strip step, the page loaded
  from `file://` and so had no origin for the bridge, selecting an interface
  presented a leftover placeholder sheet over its detail, and the lab stacked
  a second navigation bar. The page now lives on the website, the host hides
  its own bar while the lab is on screen, and WebBridgeKit 1.4.7 lets the host
  vouch for the lab page so declaration-only actions run on the user's tap;
  grant-based actions still show the consent panel first. — Scope: `Bridge` —
  Verified: `simulator` —
  Evidence: [docs/release/1.5.8/verification-172.md](docs/release/1.5.8/verification-172.md)

### Known issues

- Build 172 shipped the SDK Lab in the broken state described under Fixed:
  its directory and detail pages open, but no device call can succeed. Build
  173 is the first build in which the lab works.

- Nothing in 1.5.8 has been exercised on the shipped archive. The
  physical-device evidence comes from the isolated QA package
  `com.webbridgekit.previewqa` on an iPhone 13; the rest comes from simulator
  runs and CI.
- Not verified on a physical device: `pickImage` through the camera, a
  Universal Link launch through Apple's CDN (the association file went live
  on 2026-12-04; Apple fetches it on its own schedule), a walkthrough of the
  SDK Lab screens, and a feedback round trip with a paired device.
- CI runs `DrelUITests` only. `DrelTests` passed on the merged main tree
  (`87e62e7`, 149 cases, 1 skipped, 0 failures, iPhone simulator, 2026-12-04),
  including the four `DrelUniversalLinkTests` cases and the four
  `SDKLabFeedbackRequestTests` cases, but it is not part of CI, so a later
  unit regression would go unnoticed.
- The Skill index URL answers every client with JSON. The decided "HTML page
  unless `Accept: application/json`" variant needs a landing page that does
  not exist yet.

## [1.5.7] — 2026-12-01

### Added

- The "add app by address" screen (typing or scanning) now accepts plain
  HTTP and LAN addresses such as `http://192.168.1.10:8080` or
  `http://nas.local:5000`, so apps served from the user's own network open
  directly instead of being rejected. The screen is user-initiated and
  behaves like Safari; a push-driven fallback keeps its strict public-HTTPS
  boundary, and TestFlight builds load plain-HTTP LAN pages via
  `NSAllowsLocalNetworking` while the iOS local-network permission prompt is
  described in the app. — Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.7/verification-165.md](docs/release/1.5.7/verification-165.md)

## [1.5.6] — 2026-11-28

### Changed

- Opening an app from a push no longer dead-ends. When the app is not
  registered, its manifest cannot be verified, or the launch cannot be
  resolved, Drel now falls back to opening the app's site in the normal
  browser (push URL, then the catalog's start URL, then a host derived from
  the app id) with a dismissible "opened as web" notice; if no address is
  available it shows a plain-language reason with a diagnostics link. The
  fallback never grants native capabilities or installs an offline package. —
  Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.6/verification-161.md](docs/release/1.5.6/verification-161.md)

### Fixed

- Tapping a notification banner that fails to open its app is no longer
  silent. — Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.6/verification-161.md](docs/release/1.5.6/verification-161.md)
- The "My Apps" unavailable state now shows the actual gateway failure with
  Retry and View Diagnostics instead of a generic "no apps available"; the
  empty state offers "add from a push" and "enter an app address". — Scope:
  `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.6/verification-161.md](docs/release/1.5.6/verification-161.md)
- 57 user-facing strings that were referenced but missing from both
  localization catalogs no longer render as raw keys; a repository gate now
  fails on any missing key. — Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.6/verification-161.md](docs/release/1.5.6/verification-161.md)
- The "Add to iPhone Home Screen" guide now emits `drel://app` links; the
  previous `https://drel.app/launch/` links could not open Drel. — Scope:
  `App` — Verified: `none` —
  Evidence: [docs/release/1.5.6/verification-161.md](docs/release/1.5.6/verification-161.md)

### Added

- "Enter an app address": paste an https URL or an app id to open it, add a
  verified app to My Apps, or fall back to the web. — Scope: `App` —
  Verified: `simulator` —
  Evidence: [docs/release/1.5.6/verification-161.md](docs/release/1.5.6/verification-161.md)
- Offline-package failures are reported by cause (network, checksum,
  needs a newer Drel) instead of one generic line. — Scope: `App` —
  Verified: `simulator` —
  Evidence: [docs/release/1.5.6/verification-161.md](docs/release/1.5.6/verification-161.md)

## [1.5.5] — 2026-11-27

### Changed

- 1.5.5 is the first Store release of the fixes recorded under 1.5.4. App
  Store Connect approved 1.5.4 as build 143, which predates builds 145-159
  where those fixes landed, and that version was never released. Build 160
  is built from `main`; its app sources differ from build 159 only in a
  demo-data placeholder string. — Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.5/verification-160.md](docs/release/1.5.5/verification-160.md)

### Fixed

- On a confirmed offline cold start, an installed strong-offline package that
  passes integrity verification now launches even when a newer version
  exists, instead of failing on a version mismatch. Landed with build 156. —
  Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.5/verification-160.md](docs/release/1.5.5/verification-160.md)

### Added

- Drel Device Grant v1: an HTML app running in Drel can hold a device-bound
  login that the user approves once; later opens, refreshes and notification
  links sign in silently. Landed with builds 157-159. It is not called out in
  the Store release notes because the authorization prompt has not been
  confirmed on a physical device. — Scope: `App` — Verified: `none` —
  Evidence: [docs/release/1.5.5/verification-160.md](docs/release/1.5.5/verification-160.md)

## [1.5.4] — 2026-11-10

### Added

- Time Sensitive Notifications entitlement
  (`com.apple.developer.usernotifications.time-sensitive`) so that pushes with
  `interruption-level=time-sensitive` break through Focus mode and the silent
  switch, matching Bark's behavior. — Scope: `App` — Verified: `none` —
  Evidence: [docs/release/1.5.4/RELEASE-NOTES.md](docs/release/1.5.4/RELEASE-NOTES.md)
- Offline app diagnostics screen in Settings records local-only per-launch
  stages (launch, package, navigation, page, fallback, API) with
  whitelist-only fields and a 20-attempt cap, so offline package failures
  can be diagnosed without leaving the device. — Scope: `App` — Verified:
  `simulator` —
  Evidence: [docs/release/1.5.4/verification-154.md](docs/release/1.5.4/verification-154.md)

### Changed

- No app logic changes; the binary is rebuilt solely to carry the new
  entitlement in the provisioning profile. — Scope: `App` — Verified: `none` —
  Evidence: [docs/release/1.5.4/RELEASE-NOTES.md](docs/release/1.5.4/RELEASE-NOTES.md)

### Fixed

- The App Center offline package action compared versions as plain strings, so
  a downgrade also showed "更新离线包". The action and pending summary now
  compare versions numerically component-by-component: "更新离线包" appears
  only when the remote package is strictly newer, while same-version,
  downgrade, missing, or uncomparable versions show "重新下载离线包". —
  Scope: `App` — Verified: `simulator` — Evidence:
  [docs/release/1.5.4/verification-155.md](docs/release/1.5.4/verification-155.md)
- Store builds no longer strip `NSBluetoothAlwaysUsageDescription`. The linked
  WebBridgeKit SDK still instantiates `CBCentralManager`, so App Store Connect
  rejected builds 141–143 with `ITMS-90683`; the prompt now ships, and the
  release gates assert it is present. — Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.4/RELEASE-NOTES.md](docs/release/1.5.4/RELEASE-NOTES.md)
- Store builds re-enable `DREL_151_MICROPHONE`, restoring the revocable
  `audioLevel` action that builds 141–143 dropped from the nine-action
  allowlist described in the review notes; the archive gate checks its binary
  marker. — Scope: `App` — Verified: `simulator` — Evidence:
  [docs/release/1.5.4/app-review-notes.md](docs/release/1.5.4/app-review-notes.md)
- A push launch is now the single explicit cold-start destination: Drel no
  longer stacks the default startup app or a recent-session normal browser on
  top of an immersive HTML app route. — Scope: `App` — Verified: `simulator` —
  Evidence: [docs/release/1.5.4/verification-146.md](docs/release/1.5.4/verification-146.md)
- Notification taps and `drel://app` external launches mark themselves as the
  explicit destination even when the Scene connection payload omits the
  notification response, so the delayed recent-session restore cannot open a
  second normal browser. — Scope: `App` — Verified: `simulator` — Evidence:
  [docs/release/1.5.4/verification-147.md](docs/release/1.5.4/verification-147.md)
- Strong-offline HTML apps fall back to their signed online start URL if the
  verified local entrypoint fails to navigate, so package loading errors no
  longer leave a "Load failed" dead end. — Scope: `App`, `Bridge` — Verified:
  `simulator` — Evidence:
  [docs/release/1.5.4/verification-148.md](docs/release/1.5.4/verification-148.md)
- The offline page-readiness probe watches for late renders inside a bounded
  window and treats CSS-hidden media as invisible, so working offline
  packages are no longer switched to the online fallback by the one-shot
  DOMContentLoaded-only evaluation. — Scope: `App`, `Bridge` — Verified:
  `simulator` —
  Evidence: [docs/release/1.5.4/verification-154.md](docs/release/1.5.4/verification-154.md)
- Strong-offline installs now keep the downloaded resource manifest and
  installer metadata in separate files, while cold launch validates the active
  package and retries until its trusted manifest is visible. — Scope: `App`,
 `Bridge` — Verified: `simulator` — Evidence:
  [docs/release/1.5.4/verification-149.md](docs/release/1.5.4/verification-149.md)
- Immersive strong-offline pages now receive the same one-attempt online
  fallback as normal PWA pages, fixing delete/reinstall flows that previously
  stopped on local navigation errors. — Scope: `App`, `Bridge` — Verified:
  `simulator` — Evidence:
  [docs/release/1.5.4/verification-150.md](docs/release/1.5.4/verification-150.md)
- Strong-offline manifests can omit the duplicated `drel_offline.version`;
  Drel now inherits the version from its signed parent cache and continues to
  accept older manifests that carry the field. — Scope: `App`, `Bridge` —
  Verified: `simulator` — Evidence:
  [docs/release/1.5.4/verification-151.md](docs/release/1.5.4/verification-151.md)
- Store builds now preserve the trusted HTTPS page separately when opening a
  strong-offline package. Failed local navigation can recover online even with
  the native bridge disabled, preventing the blank immersive page reported
  after package reinstall. — Scope: `App`, `Bridge` — Verified: `simulator` —
  Evidence:
  [docs/release/1.5.4/verification-152.md](docs/release/1.5.4/verification-152.md)
- Offline package downloads now show the verified total package size and
  cumulative downloaded bytes while each resource transfers. — Scope: `App`,
  `Bridge` — Verified: `simulator` — Evidence:
  [docs/release/1.5.4/verification-153.md](docs/release/1.5.4/verification-153.md)

## [1.5.3] — 2026-11-06

Metadata-only release. The App binary is unchanged from the shipped 1.5.2
train; 1.5.3 ships App Store listing work only.

### Added

- Japanese, Korean, and German App Store descriptions and search keywords.
  — Scope: `Website` — Verified: `none` — Evidence:
  [docs/release/1.5.3/app-store-metadata.json](docs/release/1.5.3/app-store-metadata.json)
- Refined English App Store description aligned with the Simplified Chinese
  listing (inbox/favorites and signed-app bullets). — Scope: `Website` —
  Verified: `none` — Evidence:
  [docs/release/1.5.3/app-store-metadata-localizations-draft.md](docs/release/1.5.3/app-store-metadata-localizations-draft.md)

### Changed

- Primary App Store locale switches to `en-US` so markets without a
  localized listing fall back to English instead of Simplified Chinese.
  — Scope: `Website` — Verified: `none` — Evidence:
  [docs/release/1.5.3/app-store-metadata-localizations-draft.md](docs/release/1.5.3/app-store-metadata-localizations-draft.md)

## [1.5.1] — 2026-10-23

Maintenance release (build 135), shipped between 1.5.0 and 1.5.2. Detailed
release notes were not recorded at release time; no capability changes are
documented for this train. Backfilled 2026-11-06 so the changelog covers
every version configured in `project.yml`.

## Unreleased

- Build 133: added a custom immersive function panel, preserved browser state
  when returning from bookmarks, and fixed a cache-statistics thread crash.
  — Scope: `App` — Verified: `simulator` — Evidence:
  [docs/release/1.5.0/verification-133.md](docs/release/1.5.0/verification-133.md)

## [1.5.3] — 2026-11-03

### Added

- Add read-only capability and permission snapshots for trusted online and verified offline pages. — Scope: `Bridge` — Verified: `simulator` — Evidence: [docs/release/1.5.3/verification-141.md](docs/release/1.5.3/verification-141.md)
- Keep the immersive More menu and copy-link action available when WebKit is showing a blank or failed document. — Scope: `App` — Verified: `simulator` — Evidence: [docs/release/1.5.3/verification-142.md](docs/release/1.5.3/verification-142.md)

## [1.5.2] — 2026-11-01

### Added

- Prepare a signed-manifest `audioLevel` action with revocable consent and two H5 voice interaction demos. — Scope: `Bridge` — Verified: `simulator` — Evidence: [docs/testing/results/drel-voice-level/verification.md](docs/testing/results/drel-voice-level/verification.md)

## [1.5.1] — 2026-11-01

UI-only browser refinement release based on the owner-accepted build 134
source. This release changes no native actions and adds no microphone or
audio capability.

### Fixed

- Build 135 carries build 134's ordinary-browser status-bar visibility fix,
  unified short-feedback styling, and automatic collapse of the immersive
  edge control while the function panel is open. — Scope: `App` — Verified:
  `physical-device` — Evidence:
  [docs/release/1.5.1/verification-135.md](docs/release/1.5.1/verification-135.md)

## [1.5.0] — 2026-10-22

The Manifest v2 action runtime train. Drel 1.5.0 adds a narrowly scoped
declaration model for four low-impact native actions, a permission center for
reviewing and revoking grants, and a one-command permission regression gate.

### Added

- Declared native actions: trusted HTML apps can declare `haptic`,
  `vibrate`, `share` and `fullscreen` in an Ed25519-signed gateway manifest.
  A declaration is an allowlist, not a standing user grant. — Scope: `Bridge`
  — Verified: `physical-device` — Evidence:
  [docs/release/1.5.0/verification.md](docs/release/1.5.0/verification.md)
- Permission center: a single screen lists every active grant, shows the
  grant ledger diagnostics, and allows revoking a grant after an explicit
  confirmation. — Scope: `App` — Verified: `simulator` — Evidence:
  [docs/release/1.5.0/verification.md](docs/release/1.5.0/verification.md)
- Clipboard and location grants, a share icon, and an add-to-home-screen
  action in the app catalog. — Scope: `Bridge`, `App` — Verified:
  `simulator` — Evidence:
  [docs/release/1.5.0/verification.md](docs/release/1.5.0/verification.md)
- iPhone Home Screen guide: a two-step Safari flow that adds a web app to the
  Home Screen and hands the launch back to Drel. — Scope: `App` — Verified:
  `simulator` — Evidence:
  [docs/release/1.5.0/verification.md](docs/release/1.5.0/verification.md)
- One-command permission regression gate
  (`tools/run-drel-permission-regression.sh`) that produces a recording, a
  screenshot set and per-case animation artifacts. — Scope: `App`, `Website` —
  Verified: `simulator` — Evidence:
  [docs/testing/results/drel-permission-regression-README.md](docs/testing/results/drel-permission-regression-README.md)
- Favorites capture icons: a fixed-budget LRU cache serves saved icons
  first, an undecodable-miss falls back to fetching the site's favicon,
  and a favorite whose URL matches a registered gateway app prefers the
  manifest's signed icon from the same cache the home screen uses; missing
  icons are backfilled and persisted. — Scope: `App` — Verified:
  `server-test` — Evidence:
  [docs/testing/results/drel-1-5-0-109-inbox-channel/verification.md](docs/testing/results/drel-1-5-0-109-inbox-channel/verification.md)
- The push address card wears the Drel product mark: the official channel
  keeps the standard blue-violet gradient while a self-hosted channel shows
  the same mark in a teal variant. — Scope: `App` — Verified: `simulator` —
  Evidence:
  [docs/testing/results/drel-1-5-0-110-brand-merge/verification.md](docs/testing/results/drel-1-5-0-110-brand-merge/verification.md)
- Scanning a self-hosted pairing code now binds the whole service at once:
  the same origin's gateway descriptor is fetched and saved automatically,
  so the gateway never needs a separate import. — Scope: `App` — Verified:
  `server-test` — Evidence:
  [docs/testing/results/drel-1-5-0-110-brand-merge/verification.md](docs/testing/results/drel-1-5-0-110-brand-merge/verification.md)
- The default-startup-app list matches the favorites row style, preferring
  each app's manifest-declared icon. — Scope: `App` — Verified:
  `simulator` — Evidence:
  [docs/testing/results/drel-1-5-0-110-brand-merge/verification.md](docs/testing/results/drel-1-5-0-110-brand-merge/verification.md)
- The official edge matches the retired Swift relay's wire semantics:
  passive pushes go out at apns-priority 5, a positive ttl becomes a capped
  apns-expiration, direct pushes carry no self-hosted tag, and unmatched
  paths answer a clean 404 after the legacy upstream was unbound. — Scope:
  `Push`, `Server` — Verified: `server-test` — Evidence:
  [docs/testing/results/drel-1-5-0-110-brand-merge/verification.md](docs/testing/results/drel-1-5-0-110-brand-merge/verification.md)
- Key-scoped private HTML app registration: a paired device key can
  register app manifests on the official gateway without the admin key.
  Private manifests never appear in anonymous catalog listings, are visible
  only through `GET /api/v1/html-apps?key=<deviceKey>`, shadow a same-id
  global manifest for the owning key only, and are capped at 20 per key.
  The app scopes its official-gateway catalog fetch with the device push
  identity, so private apps activate through the same on-demand push path
  as global ones. — Scope: `Gateway`, `App` — Verified: `server-test`,
  `simulator` — Evidence:
  [docs/testing/results/drel-1-5-0-119-keybind/verification.md](docs/testing/results/drel-1-5-0-119-keybind/verification.md)
- Motion sensors managed action: trusted HTML apps can declare `sensors`
  in a signed manifest and subscribe to accelerometer/gyroscope streams
  through the Bridge. Raw CoreMotion data carries no system privacy
  semantics, so the signed session declaration alone gates access — no
  consent panel and no Info.plist usage key. — Scope: `Bridge` — Verified:
  `simulator` — Evidence:
  [docs/testing/results/drel-gyro-sensors/verification.md](docs/testing/results/drel-gyro-sensors/verification.md)
- The gyro demo adds an on-page Bridge diagnostics panel with runtime
  identity, sensor availability, call/event logs, and synthetic tilt for
  simulator game-loop checks. — Scope: `Website`, `Bridge` — Verified:
  `simulator` — Evidence:
  [docs/testing/results/drel-gyro-sensors/verification.md](docs/testing/results/drel-gyro-sensors/verification.md)

### Changed

- The Home app shelf now offers **浏览全部应用**, listing every app in the
  active gateway's signed catalog. Users can inspect source origins, signature
  key, declared Bridge capabilities, and routes before opening an app or
  explicitly adding it to Home. — Scope: `App` — Verified: `simulator` —
  Evidence:
  [docs/testing/results/drel-app-catalog-browser/verification.md](docs/testing/results/drel-app-catalog-browser/verification.md)
- The signed app catalog now restores the shared navigation bar and exposes
  an explicit **返回我的应用** action, so closing a catalog-launched web app
  returns to the catalog list without trapping the user there. — Scope:
  `App` — Verified: `simulator` — Evidence:
  [docs/testing/results/drel-gyro-sensors/verification.md](docs/testing/results/drel-gyro-sensors/verification.md)
- Home app badges now reflect offline availability in three states: no offline
  capability, offline-capable but not installed, and installed. Capable apps
  show a cloud-download badge before installation, while installed apps switch
  to a green cloud badge. — Scope: `App` — Verified: `simulator` — Evidence:
  [docs/release/1.5.0/home-offline-badge.png](docs/release/1.5.0/home-offline-badge.png)
- The collapsed immersive control exposes only a 20pt edge sliver, one third
  less than the previous 30pt control, while keeping the arrow and its enlarged
  hit target intact. — Scope: `App`, `Bridge` — Verified: `simulator` —
  Evidence:
  [docs/testing/results/drel-1-5-0-122-immersive-inset/verification.md](docs/testing/results/drel-1-5-0-122-immersive-inset/verification.md)
- Immersive web apps now separate collapsing the floating controls from
  closing the page: the edge arrow only collapses the toolbar, `×` closes the
  immersive browser, and a left-edge rightward swipe returns through page
  history without exiting. Full-document navigation, `location.href`,
  `location.assign`, `window.open(..., "_self")`, `history.pushState`, hash
  routes and `history.replaceState` were checked in the simulator. — Scope:
  `App`, `Bridge` — Verified: `simulator` — Evidence:
  [docs/testing/results/drel-1-5-0-121-navigation/verification.md](docs/testing/results/drel-1-5-0-121-navigation/verification.md)
- The official Action Demo adds a visible route lab covering A-tag, full-document, History API, and hash navigation; its signed demo manifest advances to cache version 4. — Scope: `Website`, `Gateway` — Verified: `manual` — Evidence:
  [docs/release/1.5.0/verification-128.md](docs/release/1.5.0/verification-128.md)
- The inbox presents one three-segment view — Unread (the default),
  Recent, Groups — replacing the previous display-mode control plus
  filter menu. — Scope: `App` — Verified: `simulator` — Evidence:
  [docs/testing/results/drel-1-5-0-109-inbox-channel/verification.md](docs/testing/results/drel-1-5-0-109-inbox-channel/verification.md)
- Tapping a notification banner switches the inbox view and the in-app
  sending context to the channel that delivered the message, then opens
  it. — Scope: `App` — Verified: `manual` — Evidence:
  [docs/testing/results/drel-1-5-0-109-inbox-channel/verification.md](docs/testing/results/drel-1-5-0-109-inbox-channel/verification.md)

- The active gateway identity is synced at app launch, so a grant issued
  under one gateway is never evaluated against another gateway's manifest.
  — Scope: `App`, `Gateway` — Verified: `simulator` — Evidence:
  [docs/release/1.5.0/verification.md](docs/release/1.5.0/verification.md)
- The permission center is presented modally and closes with an explicit
  close button. — Scope: `App` — Verified: `simulator` — Evidence:
  [docs/release/1.5.0/verification.md](docs/release/1.5.0/verification.md)
- The action demo shares the app's own name and current URL instead of a
  fixed string. — Scope: `Website` — Verified: `simulator` — Evidence:
  [docs/release/1.5.0/verification.md](docs/release/1.5.0/verification.md)
- The gateway signs action-level capability declarations so a manifest can
  declare `haptic` for one origin without declaring every other action.
  — Scope: `Gateway` — Verified: `server-test` — Evidence:
  [docs/release/1.5.0/verification.md](docs/release/1.5.0/verification.md)
- The server enforces APNs payload and expiration limits. — Scope: `Server` —
  Verified: `server-test` — Evidence:
  [docs/release/1.5.0/verification.md](docs/release/1.5.0/verification.md)

### Fixed

- The app clears expired manifest records and the seeded development fixtures
  on launch, so an upgraded install no longer shows leftover Tetris, notes,
  news, and shop entries in Storage. The manifest store now actually consults
  its expiry predicate, and saves happen after the lock so cleanup cannot
  deadlock. — Scope: `App` — Verified: `simulator` — Evidence:
  [docs/testing/results/drel-1-5-0-113-cleanup/verification.md](docs/testing/results/drel-1-5-0-113-cleanup/verification.md)
- Store builds strip every bundled HTML fixture and fixture stylesheet. The
  six Drel 1.0 Bridge pages now live only on the website under their versioned
  `/test/bridge/v1/` path; the app had never loaded the bundle duplicates.
  — Scope: `App` — Verified: `simulator` — Evidence:
  [docs/testing/results/drel-1-5-0-113-cleanup/verification.md](docs/testing/results/drel-1-5-0-113-cleanup/verification.md)
- The action demo manifest now declares the location action with its actual
  wire name, `getLocation`, and the site gate verifies all seven declared
  actions so review testing cannot drift from the Store allowlist. —
  Scope: `Website` — Verified: `server-test` — Evidence:
  [docs/testing/results/drel-1-5-0-113-cleanup/verification.md](docs/testing/results/drel-1-5-0-113-cleanup/verification.md)
- Third-party approval submits now carry only the one-time ticket, request
  identifier, action, revision and structured values. The temporary approval
  identity screen, device key-pair and signed actor assertion were removed so
  any service can accept a Drel approval with just a short-lived ticket. —
  Scope: `App`, `Server` — Verified: `simulator` — Evidence:
  [docs/testing/results/drel-1-5-0-112-one-time-ticket/verification.md](docs/testing/results/drel-1-5-0-112-one-time-ticket/verification.md)
- Receiving multiple unread push notifications with URLs no longer triggers
  bulk automatic browser navigation on background import; only the single
  notification explicitly tapped by the user opens its destination. — Scope:
  `App`, `Push` — Verified: `simulator` — Evidence:
  [docs/testing/results/drel-1-5-0-111-batch-push-routing/verification.md](docs/testing/results/drel-1-5-0-111-batch-push-routing/verification.md)
- The message detail bottom navigation pill order places "Previous" on the
  left and "Next" on the right, matching standard reading and swipe directions.
  — Scope: `App` — Verified: `simulator` — Evidence:
  [docs/testing/results/drel-1-5-0-111-batch-push-routing/verification.md](docs/testing/results/drel-1-5-0-111-batch-push-routing/verification.md)
- The official inbox view again shows the official messages that the
  migration-window edge mistakenly tagged as self-hosted; genuine
  self-hosted relay messages remain scoped to their channel. — Scope:
  `App`, `Push` — Verified: `manual` — Evidence:
  [docs/testing/results/drel-1-5-0-109-inbox-channel/verification.md](docs/testing/results/drel-1-5-0-109-inbox-channel/verification.md)
- The in-app test send, address copy and ringtone try actions follow the
  selected push channel instead of always hitting the official server. —
  Scope: `App` — Verified: `simulator` — Evidence:
  [docs/testing/results/drel-1-5-0-108-channel-fixes/verification.md](docs/testing/results/drel-1-5-0-108-channel-fixes/verification.md)
- A test-send response that is HTTP 200 but not the push JSON is reported
  as a failure instead of "sent", so a misrouted gateway can no longer mask
  itself as success. — Scope: `App` — Verified: `manual` — Evidence:
  [docs/testing/results/drel-1-5-0-108-channel-fixes/verification.md](docs/testing/results/drel-1-5-0-108-channel-fixes/verification.md)
- Bark path pushes (`GET /<key>/<title>/<body>`) deliver instead of falling
  into the push-discovery document on the official edge. — Scope: `Push` —
  Verified: `server-test` — Evidence:
  [docs/testing/results/drel-1-5-0-108-channel-fixes/verification.md](docs/testing/results/drel-1-5-0-108-channel-fixes/verification.md)
- The notifications tab unread badge counts only the channel the inbox is
  viewing, while the app icon keeps the global count; both refresh the
  moment the channel switches. — Scope: `App` — Verified: `physical-device`
  — Evidence:
  [docs/testing/results/drel-1-5-0-108-channel-fixes/verification.md](docs/testing/results/drel-1-5-0-108-channel-fixes/verification.md)
- The self-hosted Go relay serves a one-time QR pairing page at
  `/self-hosted/pair`, so a deployment pairs with one scan instead of a
  manual API call. — Scope: `Server` — Verified: `server-test` — Evidence:
  [docs/testing/results/drel-1-5-0-108-channel-fixes/verification.md](docs/testing/results/drel-1-5-0-108-channel-fixes/verification.md)
- "Always allow" grants now survive an app relaunch. — Scope: `App` —
  Verified: `simulator` — Evidence:
  [docs/testing/results/drel-permission-flow-101/verification.md](docs/testing/results/drel-permission-flow-101/verification.md)
- Revoking a web grant asks for confirmation and the button keeps a tappable
  hit area. — Scope: `App` — Verified: `simulator` — Evidence:
  [docs/release/1.5.0/verification.md](docs/release/1.5.0/verification.md)
- The hosted `/launch/` handoff retries when its standalone page becomes
  visible again, so returning to the Home Screen web app can trigger the app
  URL without force-quitting Drel. — Scope: `Website` — Verified:
  `physical-device` — Evidence:
  [docs/release/1.5.0/verification.md](docs/release/1.5.0/verification.md)
- The TestFlight upload no longer aborts when `altool` exits non-zero, and a
  duplicate build upload is treated as success. — Scope: `Server` — Verified:
  `manual` — Evidence:
  [docs/release/1.5.0/verification.md](docs/release/1.5.0/verification.md)
- The TestFlight upload reads `processingState` correctly and no longer
  references an undefined `UPLOAD_JSON`. — Scope: `Server` — Verified:
  `manual` — Evidence:
  [docs/release/1.5.0/verification.md](docs/release/1.5.0/verification.md)
- Favorites visibility and the default startup app are restored in the store
  build. — Scope: `App` — Verified: `simulator` — Evidence:
  [docs/release/1.5.0/verification.md](docs/release/1.5.0/verification.md)
- Home navigation adapts to iOS scenes. — Scope: `App` — Verified:
  `simulator` — Evidence:
  [docs/release/1.5.0/verification.md](docs/release/1.5.0/verification.md)
- Opening an app from an inbox message detail now routes through the push
  catalog coordinator: the gateway manifest is fetched and the activation
  recorded before the app resolves and opens, so a first open no longer
  dead-ends with `应用未注册` when the local catalog has not synced yet.
  — Scope: `App` — Verified: `simulator` — Evidence:
  [docs/testing/results/drel-1-5-0-119-keybind/verification.md](docs/testing/results/drel-1-5-0-119-keybind/verification.md)

### Security

- The Store build keeps only the four declared actions in the host allowlist;
  every other Bridge action is rejected before handler dispatch. Remote pages
  still receive no general JavaScript-to-native Bridge. — Scope: `Bridge` —
  Verified: `physical-device` — Evidence:
  [docs/release/1.5.0/verification.md](docs/release/1.5.0/verification.md)
- A manifest update that removes an action also drops the dependent grant
  identity; a legacy broad capability marker cannot authorize a v2 action.
  — Scope: `Bridge`, `App` — Verified: `simulator` — Evidence:
  [docs/release/1.5.0/verification.md](docs/release/1.5.0/verification.md)

### Known issues

- The real-device Safari add-to-Home-Screen path still needs a manual
  confirmation on the signed phone build. — Verified: `none`
- `testHomeTileLongPressShowsSettingsAndPhoneShortcutGuide` still asserts the
  retired single-step guide copy and must be updated to the two-step labels.
  — Verified: `none`

## [1.4.1] — 2026-10-18

Hotfix train for the 1.4 line. The marketing version and the 1.4.1 build
(89) stay frozen so the App Store record is never rewritten in place.

### Changed

- The website points at the split Drel and WebBridgeKit-Framework
  repositories, and adds the App Store destination and the Bark comparison
  guides. — Scope: `Website` — Verified: `manual` — Evidence:
  [docs/testing/results/drel-1.4.1-89-iphone-validation/README.md](docs/testing/results/drel-1.4.1-89-iphone-validation/README.md)

### Verified

- Physical iPhone walkthrough of push registration, favorites upgrade
  continuity, inbox rendering, offline app launch, deep-link parameter
  routing and real APNs banner delivery. — Scope: `App`, `Push` — Verified:
  `physical-device` — Evidence:
  [docs/testing/results/drel-1.4.1-89-iphone-validation/README.md](docs/testing/results/drel-1.4.1-89-iphone-validation/README.md)

## [1.4.0] — 2026-09-14

The first release with the trusted-HTML-app model, strong offline packages
and deep links.

### Added

- Favorites: save frequently used pages, pin and unpin with a full swipe, and
  reopen saved apps in fullscreen. — Scope: `App` — Verified:
  `physical-device` — Evidence:
  [docs/testing/results/drel-1.4.1-89-iphone-validation/README.md](docs/testing/results/drel-1.4.1-89-iphone-validation/README.md)
- Trusted HTML apps: import a gateway configuration you trust; app metadata
  comes from Ed25519-signed manifests with declared routes and optional
  offline packages. — Scope: `App`, `Gateway` — Verified: `physical-device` —
  Evidence:
  [docs/testing/results/drel-1.4.1-89-iphone-validation/README.md](docs/testing/results/drel-1.4.1-89-iphone-validation/README.md)
- Strong offline mode: app resources are verified with SHA-256 and stored
  locally so they launch without a network. — Scope: `App` — Verified:
  `physical-device` — Evidence:
  [docs/testing/results/drel-1.4.1-89-iphone-validation/README.md](docs/testing/results/drel-1.4.1-89-iphone-validation/README.md)
- Notification avatars: a push can include an HTTPS image URL shown as the
  sender avatar. — Scope: `App`, `Push` — Verified: `physical-device` —
  Evidence:
  [docs/testing/results/drel-1.4.1-89-iphone-validation/README.md](docs/testing/results/drel-1.4.1-89-iphone-validation/README.md)
- `drel://app` deep links: open a specific route in a registered trusted app.
  Arbitrary URL passthrough is not supported. — Scope: `App` — Verified:
  `physical-device` — Evidence:
  [docs/testing/results/drel-1.4.1-89-iphone-validation/README.md](docs/testing/results/drel-1.4.1-89-iphone-validation/README.md)

### Changed

- The Inbox gained clearer search, grouping, unread and pinned-message
  management. — Scope: `App` — Verified: `physical-device` — Evidence:
  [docs/testing/results/drel-1.4.1-89-iphone-validation/README.md](docs/testing/results/drel-1.4.1-89-iphone-validation/README.md)

### Security

- Remote pages receive no JavaScript-to-native Bridge. — Scope: `Bridge` —
  Verified: `physical-device` — Evidence:
  [docs/testing/results/drel-1.4.1-89-iphone-validation/README.md](docs/testing/results/drel-1.4.1-89-iphone-validation/README.md)

## [1.0.1] — 2026-08-20

### Fixed

- The default startup app is restored in the store build. — Scope: `App` —
  Verified: `simulator` — Evidence: `none`

[Unreleased]: https://github.com/dyyz1993/Drel/compare/v1.5.0...HEAD
[1.5.0]: https://github.com/dyyz1993/Drel/releases/tag/v1.5.0
[1.4.1]: https://github.com/dyyz1993/Drel/releases/tag/v1.4.1
[1.4.0]: https://github.com/dyyz1993/Drel/releases/tag/v1.4.0
[1.0.1]: https://github.com/dyyz1993/Drel/releases/tag/v1.0.1
