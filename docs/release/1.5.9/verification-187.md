# Drel 1.5.9 verification record (build 187)

Build 187 = build 186 with:

- WebBridgeKit `ef8e9da` (1.5.13) → `ce453a3` (framework #38):
  `NotificationPayloadMapper` fills the existing `MessagePayload.createdAt`
  with the delivery time (the caller's `UNNotification.date` → the extension
  record's `wbkDeliveredAtMs` → the legacy whole-second `timestamp` → now),
  and `MessageEngine.receive` uses it for a first-time receive instead of
  `Date()`.
- Inbox arrival time (from user feedback on build 186: a batch that piled up
  while the app was closed all showed the time the app was opened): the
  notification extension record carries `wbkDeliveredAtMs` (one millisecond
  reading shared with the record's file name, written after the custom keys),
  the foreground and banner-tap paths pass `UNNotification.date`, and
  `tools/verify-inbox-replay-simulator.sh` is the new gate for the cold-launch
  import.
- `makeMessagePayload` moves to `AppDelegate+NotificationPayload.swift`
  because `AppDelegate.swift` sits at the SwiftLint `file_length` limit.

## Before the archive

- `xcodebuild build-for-testing -workspace Drel.xcworkspace -scheme Drel` —
  `TEST BUILD SUCCEEDED` (simulator `Drel iPhone CI`, iOS 18.3, Xcode 27.3);
  0 warnings in the changed files.
- `bash tools/verify-project-generated.sh` — PASS (370 Swift files, Pods in
  sync).
- `swiftlint lint --quiet --config .swiftlint.yml` on the changed files — no
  new findings; `AppDelegate.swift` is 986 lines after the helper moved out
  (it was at the 1000-line error line).
- `python3 tools/verify-docs-links.py`, `verify-repo-hygiene.py`,
  `verify-drel-developer-docs.py` — PASS.
- The remaining gates and their logs are in
  `build/reports/release-1.5.9-187.md` (`bash tools/release-drel.sh test 1.5.9 187`).

## Replay arrival time (simulator `Drel iPhone CI`, iOS 18.3, 2026-12-19)

- `DrelTests/PendingMessageImporterTests` — **2/2 PASS** (0.03 s): an
  extension record delivered an hour earlier is stored at that instant, and
  three records landing within one second keep distinct times 0.25 s apart.
- `tools/verify-inbox-replay-simulator.sh` — **5 passed, 0 failed**: three
  records delivered at 17:27:56, 17:28:56 and 17:29:56 were found in the
  persisted inbox with exactly those receive times after the app was opened at
  18:27:56, in arrival order, with no record left in the App Group.
- Negative control for the gate's assertions: a store stamped at the opening
  time instead of the arrival time fails 4 of its 5 checks.
- NSE binary marker: `strings -a
  Drel.app/PlugIns/NotificationServiceExtension.appex/NotificationServiceExtension.debug.dylib
  | grep -c wbkDeliveredAtMs` → 1 (a Debug build keeps the extension's code
  in `.debug.dylib`; the executable next to it is a stub).
- The extension's three source files type-check on their own
  (`swiftc -typecheck` against the simulator SDK with
  `WBKPushWireContract.swift`).
- Framework `MessagePayloadTests` + `MessageEngineTests` (4 + 2 new cases)
  and the old-lines negative control for the two test layers above were still
  queued behind this Mac's load gate when this record was written; their
  results land in framework #38.

Limits of this evidence:

- The simulator does not launch the Notification Service Extension for
  `simctl push` (three `mutable-content` pushes, zero extension log lines),
  so the extension's own write is proven only by type-check and the binary
  marker until the device check below.
- Messages stored by earlier builds with the wrong time are not repaired —
  nothing records their real arrival time.
- The Tier-2 server-history import is inert and unchanged: its decoder does
  not match the shape the Worker returns.

## Device-only items to confirm on TestFlight

- Leave Drel closed, send three pushes a few seconds apart, wait a few
  minutes, then open the app: the three messages show their sending times,
  newest first, below anything that arrived while the app was open. Before
  the fix they all took the opening time.
- A banner tapped long after it arrived opens a message whose receive time is
  the arrival, not the tap.
