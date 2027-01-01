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

## Rollback

Before distribution, discard the candidate and keep the existing build. During a beta, stop distributing the affected build and retain the previous eligible build. For a public release, stop phased rollout if available and submit a corrected build with a higher version. Keep existing gateway data and device keys intact. The app, website and API Worker have separate deployment histories.
