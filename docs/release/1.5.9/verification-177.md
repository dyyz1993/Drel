# Drel 1.5.9 verification record (build 177)

Build 177 = build 176 with a 调用 button on every SDK Lab interface a page
can exercise (PR #72). Everything else is as recorded in
`verification-174.md` … `verification-176.md`.

## SDK Lab buttons — Scope `App`

- Before: 23 catalogue entries, 6 with a device demo. `demo:` was only the
  switch that shows the 设备体验 card, so 12 entries were documentation pages.
- After: `demo:` added to `pickImage`, `pickVideo`, `getLocation`, `share`,
  `fullscreen`, `clipboard`, `addToHomeScreen`, `getCapabilities`, `runtime`.
  15 of 23 have a button.
- `runtime` is `window.DrelRuntime`, a page global, not a bridge action. The
  lab page gained a `read` kind: its button is labelled 读取 运行环境 and
  reports the object like a call response. Deployed to drel.app before the
  build.
- The eight without a button — `push`, `bark-push`, `approval-status`,
  `approval-response` (server endpoints), `route`, `offline`, `app-link`
  (host protocols / external links), `open-web-preview` (a multi-step SDK
  flow that needs a one-time URL; the 示例应用 page has the real demo) — now
  show a one-line 触发方式 explanation (`howItIsTriggered`) on their page.
- Guard: `SDKLabVerdictTests.testCatalogueEntriesAreWellFormed` fails any
  entry with neither a `demo` nor a `howItIsTriggered`, and pins the exact
  list of 8 explained ones. It caught 5 entries the first pass missed.
  Known-bad: removing `demo: "share"` fails it (exit 65).
- `SDKLabVerdictTests` + `SDKLabLogTests` 30 / 30; `SDKLabNavigationTests`
  3 / 3 locally on the online lab page; PR #72 CI 9 / 9 (the first Smoke run
  failed on `Failed to get matching snapshot` for the lab cases while the
  runner was under load; identical cases pass locally and on rerun).
- **Not verified on a device**: the 9 new buttons. They share the call path
  the existing UI cases exercise (`vibrate`, `sensors`, `captureScreenshot`).
  A device pass over them is the acceptance step for this build.
