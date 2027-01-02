# Drel 1.5.11 build 189 verification

The candidate uses `Drel15Store` and `Drel15Release`. The publisher passes the marketing version and build number to both targets at archive time. The SDK is pinned to `c60068d5da89663459939e1cfd9bdfca1cac7594`. Its only change from `4c795d7` is a Debug compilation guard on the browser diagnostic script. The experimental localPeer branch and later WebSocket behavior changes are excluded.

## Evidence before signing

| Surface | Evidence | Scope |
| --- | --- | --- |
| SDK | [20 suites](https://github.com/dyyz1993/WebBridgeKit-Framework/actions/runs/53008063098) with 4,214 passes, zero failures and three skips | Baseline SDK `4c795d7` before the diagnostic guard |
| App | [PR 210](https://github.com/dyyz1993/Drel/pull/210) with 360 unit tests passed, one skipped and 11 smoke tests passed | Before the Store launch fix |
| Store configuration | [PR 211](https://github.com/dyyz1993/Drel/pull/211) adds a check against the actual Store flags. The old startup path fails and the corrected path registers cleanup once. | Source configuration, separate from device testing |
| Long messages | [Simulator journey](../../testing/results/stored-content-app.md) and [gateway and relay checks](../../testing/results/private-cloudflare-push.md) | Seeded inbox, live gateway round trips, offline retry and cache |

## Publication checks

Use the candidate PR for results tied to a specific commit. Before public rollout, verify the signed archive and exported IPA, confirm delivery through APNs on an iPhone and repeat the upgrade and deletion flow. The simulator cannot prove those steps. No upload or review submission is implied by this record.

## After the archive (2027-01-01)

The signed candidate is Drel `b1dab0b081e8208cd1b1b9f098e9d7bb52ca91fc`
with SDK `c60068d5da89663459939e1cfd9bdfca1cac7594`. Main has moved since,
but not in the app's compile inputs: `SuperApp/`, `NotificationServiceExtension/`,
`Sources/`, `project.yml`, `Podfile.lock` and `framework-revision.txt` are
identical. What changed is the self-hosted guide (#223), the Worker deploy
check and edge version (#225), the site icon links and the Chinese guide's
status line (#226, #227) and the site browser check in CI (#228).

| Step | Result |
| --- | --- |
| TestFlight | Uploaded 2027-01-01 06:24 UTC from the RC2 export with altool 27.30.2: `UPLOAD SUCCEEDED with no errors`, delivery UUID `1caf6b87-26ce-44cb-9fe8-bd449940fb8a`, which is the build id. Apple reported `VALID` at 06:25 UTC and `IN_BETA_TESTING`. |
| App Store Connect | Version 1.5.11 created (`3fad405d-2b68-4748-a833-63ccb6a6e685`, "Prepare for Submission") with build 189, the five localizations of `app-store-metadata.json` and a 3,937-character review note (the Markdown file is 4,919 characters; the field takes 4,000). No submission was created. |
| Official API | `/health` reports `2027.01.01-approval-id`; see the [edge version check](../../testing/results/edge-version-check.md). |
| Website | Run [53103925197](https://github.com/dyyz1993/Drel/actions/runs/53103925197) published main `2a2d7f6` after the patch-scope CI gate; see the [site reference pages](../../testing/results/site-reference-pages.md). |
| App Store review | Submitted 2027-01-01 22:22 CST from App Store Connect with "release automatically" (the API key cannot submit). Read from the App Store Connect API every ten minutes: `WAITING_FOR_REVIEW` until 2027-01-02 10:32 CST, `IN_REVIEW` from then, `READY_FOR_SALE` at 11:12 CST. |

Still open after the release: the device checks listed above. The review was
submitted with the checklist open — of its sixteen items only 3.1b had been
reported back as passing — so they remain to be done on the released build.
The `/docs/zh/` status line says 1.5.11 is on the App Store.

## Rollback

Before distribution, discard the candidate and keep the existing build. During a beta, stop distributing the affected build and retain the previous eligible build. For a public release, stop phased rollout if available and submit a corrected build with a higher version. Keep existing gateway data and device keys intact. The app, website and API Worker have separate deployment histories.
