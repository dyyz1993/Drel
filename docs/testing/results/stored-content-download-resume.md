# Stored content download — outlives the screen, shared between screens

A stored-content message whose text was still on the gateway stayed on
「正在从你的网关载入…」every time it was opened on a slow link, because the
detail screen cancelled the download when it was closed and the next opening
started it over.

## What was seen (2027-01-01, physical device)

Acceptance of 1.5.11 build 189 on an iPhone 13 (iOS 18.7.3), paired with a Go
relay behind an Nginx Proxy Manager ingress. Four contents were pushed and
opened:

| Content | Plaintext | On the wire (gzip) | Opened by the phone |
|---|---|---|---|
| Markdown, short | 352 B | 792 B | shown |
| HTML | 2,517 B | 3,540 B | shown |
| Package | 1,976 B | 2,856 B | shown |
| Markdown, long | 22,605 B | 29,424 B | never seen —「不能加载」 |

The two logs on the gateway path (times UTC+8) tell what happened to the long
one. The relay answers each fetch at once (`fetchedAt` in its content index);
the ingress logs when it has finished sending to the phone.

| Time | Where | Event |
|---|---|---|
| 18:43:18 | relay | fetch answered |
| 18:43:23 | gateway nginx | 29,445 B handed to the ingress |
| 18:43:25 | ingress | 499, 0 B sent — the phone closed the connection (7 s after asking) |
| 18:43:27 | ingress | 499, 0 B sent — opened again, closed again after 2 s |
| 18:43:50 | gateway nginx | third fetch handed to the ingress |
| 18:43:57 | ingress | 200, 29,424 B sent — seven seconds on the last leg |

The three small contents took 0.2–1.7 s from the relay's answer to the last
byte at the ingress; the long one took seven. That is the phone's link to
this gateway, about 4 KB/s for a body of that size: enough for a 3 KB page
in a second or two, not for 29 KB in the time a user waits. Closing the
message cancelled the request — `deinit` cancelled the screen's task, which
cancelled the `URLSession` task — so each reopening began at zero.

## What it is not

- The reader. `DrelStoredContentLoader.read` walks `URLSession.AsyncBytes`
  one byte at a time; the same loop read 29,445 B in 0.8 ms on the iOS 18.3
  simulator runtime and 0.5 ms on macOS (loopback), and 0.5 ms over TLS +
  HTTP/2 + gzip from a local stand-in server on both.
- The gateway and its ingress. The same ingress handed 23 KB to this Mac in
  8–12 ms on a warm connection, with the same `URLSession` shape.
- The renderer. The Markdown renderer is line-based and has no trap for this
  document; the short Markdown rendered on the device.

## Fix

`DrelStoredContentLoader.load` keeps the download itself in a small registry
keyed by content id, session and cache directory. The task is detached: the
screen that started it only waits for its value, so closing the screen
cancels that wait, not the download. A second screen opened while it is under
way gets the same task and the same answer; the entry is removed before the
answer is out, so what is asked afterwards starts a download of its own. The
download runs at `.userInitiated`, the priority it had when it was the
screen's own task.

The limits are unchanged: the answer is still abandoned at `maxBytes`, a
refusal still cancels the request, and a failed download can be retried.

## Reproduce

```sh
# unit tests (needs a booted simulator or any iOS Simulator destination)
xcodebuild test -workspace Drel.xcworkspace -scheme Drel -sdk iphonesimulator \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -only-testing:DrelTests/DrelStoredContentTests

# the journey on a booted simulator: a real Go relay, four notifications, the UI test
bash tools/verify-drel-stored-content-simulator.sh
```

`testLoaderSharesTheDownloadAndLetsItOutliveTheScreen` is the new case: a
stub gateway that hands over 16 KiB every 50 ms, a first screen that is
cancelled while the second is open. It asserts one request from the gateway,
that the stub's `stopLoading` is not called, that the second screen gets the
download's answer after all twenty chunks, and that a later ask is a new
request. Against the loader before the fix the same test fails on every
assertion: two requests instead of one, the stub stopped by the cancelled
screen, and the second screen left with a dropped connection.

## Verification

Run on 2027-01-01 at commit `2a9dc7e` on a borrowed Mac (Xcode 27.2, a
disposable iPhone on the iOS 27.2 simulator), with the pull request's hosted
checks alongside.

| Check | Result |
|---|---|
| `DrelTests/DrelStoredContentTests` on the fixed loader | 17 passed, 0 failed, 0 skipped; the new case in 1.0 s |
| The new case on the loader before the fix (`1e2752c`) | 0 passed, 1 failed — on every assertion: `("2") is not equal to ("1")` (a second screen joins the download under way), `XCTAssertFalse failed` (closing a screen does not stop the download), `.offline` where the download's answer was expected, `("2") is not equal to ("20")` (the download ran to the end), `("3") is not equal to ("2")` |
| `tools/verify-drel-stored-content-simulator.sh` on the restored loader | 16 passed, 0 failed: the Go relay, pairing, four contents, `StoredContentUITests`, the offline and retried states, no APNs send |
| Hosted CI on PR #230 | Build (with the unit tests), SwiftLint, Repository Conventions, Design System Lint, Release Purity — all pass |

On the physical device, build 189 — which does not carry this change —
opened the long Markdown once the screen was kept open for the whole
download, and from the cache afterwards: the content and the gateway were
never at fault.
