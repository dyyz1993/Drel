# Drel 1.5.9 verification record (build 176)

Build 176 = build 175 with `captureScreenshot` allowlisted in the right
place. Everything else is as recorded in `verification-174.md` and
`verification-175.md`.

## The defect — Scope `App`

- Symptom (physical iPhone 13, build 174, reported by the user): every call
  to `captureScreenshot` from the SDK Lab returned
  `{"error":"Action is not enabled by the host policy"}` (HTTP-bridge code 403).
- Cause: `DrelCaptureEditorPresenter.installAsCaptureEditor()` inserted the
  action into `nativeActionAllowlist` when it ran (AppDelegate line 90), but
  the `#elseif DREL_V2_MANAGED_ACTIONS_ONLY` branch right after it **assigns**
  the list (`nativeActionAllowlist = [...]`), discarding the insert.
  `pickImage` / `pickVideo` were unaffected because their `formUnion` runs
  after the assignment.
- Why nothing caught it: the archive gate greps the binary for the
  `captureScreenshot` literal — present. The UI test that calls the action
  runs in the Debug configuration, which has no `DREL_V2_MANAGED_ACTIONS_ONLY`
  and takes the other branch. The release gate parses the source for
  `insert(...)` lines but not their order. Every gate was green on a build
  where the action could not run.

## The fix

- The `insert("captureScreenshot")` now lives beside the media-pick
  `formUnion`, after the assignment, behind its own `DREL_159_SCREEN_CAPTURE`.
- `tools/verify-drel-v2-action-policy.sh` asserts the order: the insert's
  line must be greater than the assignment's line. Known-bad: moving the
  insert back before the assignment fails with
  `captureScreenshot must be allowlisted AFTER the list assignment (assign at 101, insert at 97)`.
- AppDelegate stays under its 1288-line baseline (1286) by folding the
  audioLevel probe.

## Verification

- `verify-drel-v2-action-policy.sh`: PASS; known-bad FAIL as above.
- `architecture-lint.sh` 0 errors; swiftlint 0 errors.
- **Not yet verified on hardware**: the fix needs a physical device running
  build 176 to tap 调用 截图标注 once. That is the acceptance step for this
  build; until it is done the action is "fixed in source, unproven on device".
