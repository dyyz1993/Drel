# Drel 1.5.10 build 188 — verification record

Status: recorded 2026-12-30 before the TestFlight upload. This build is main
`c2a5f92` (PR #185, Cloudflare private deployment, QR pairing, private app
gateway and MCP publishing of offline apps) plus the release documents; it
contains no source change beyond what #185 merged. WebBridgeKit is pinned at
`d0ba635`, the same revision as 1.5.9.

## What was verified, and where

| Surface | How | Result | Record |
|---|---|---|---|
| Private Worker, Pages deploy route, official Worker | `npm test` in `infra/cloudflare/drel-private`, `infra/cloudflare/drel-deploy`, `infra/cloudflare/drel-api-proxy`; `node tools/test-private-relay.mjs` | passed (private 5, official 120 with 1 skip) | [private push](../../testing/results/private-cloudflare-push.md), [private offline apps](../../testing/results/private-offline-apps.md) |
| iOS import and bundle validation | `PrivatePushImportTests` 3/3, `PrivateOfflineBundleTests` 1/1 under Xcode on the maintainer's Mac | passed | [private push, macOS section](../../testing/results/private-cloudflare-push.md) |
| Native pairing entry | 设置 → 推送通道 → 添加或管理自定义通道 → 扫描配置码: camera prompt with the purpose string; denial falls back to the paste alert (simulator, iPhone 15 / iOS 18.3) | passed; crash scan `total: 0` | same record |
| App build on the release tree | PR #185's CI `Build` job and main run [52761860689](https://github.com/dyyz1993/Drel/actions/runs/52761860689) (5 required jobs) after the merge | passed | GitHub Actions |
| Regression of the integrated branch | `local/drel-all` (main + #185 + #186 + #188 + #187, SDK `a0e3201`): six UI suites (smoke 11, SDKLabNavigation 6, SDKLabPreconditions 6, ScreenshotAnnotationEditor 21, SDKLabExperience 23 with a fresh identity, UIFidelity 19), `DrelTests` 344/344, crash scan 0; `ModuleAvailabilityTests` 19/25 with the same six failures as `origin/main` | no regression against `origin/main`; not this exact tree | maintainer's records, 2026-12-30 |
| Production API after the #185 deploy | `/health`, `/managed-push/health`, the new `/api/v1/events/pull` (off), push routes with a fake device key | unchanged behaviour for existing routes | maintainer's records, 2026-12-30 |
| Website after the #185 deploy | run [52774208823](https://github.com/dyyz1993/Drel/actions/runs/52774208823); live files compared byte for byte with a local build | identical apart from packaging timestamps | maintainer's records, 2026-12-30 |
| Release gates on this tree | `verify-release-notes.py`, `verify-release-identity.py --marketing 1.5.10 --build 188`, `verify-docs-links.py`, `verify-repo-hygiene.py`, Go and Worker tests, website check | see the release report | `build/reports/release-1.5.10-188.md` |

The hosted simulator jobs of PR #185 and of main did not finish on 2026-12-30:
GitHub assigned no macOS runner to them within their queue time. They are not
required for a patch release and are not counted above.

## Not verified on a physical device

These are what this TestFlight build is for. None of them is claimed in the
release notes as verified.

- Scanning a real pairing code with the camera on an iPhone, and receiving a
  notification through a privately deployed gateway.
- The one-click Cloudflare deployment end to end from the website with a real
  account: the authorization consent was exercised once; the provisioning
  write (script upload, Durable Object migration, subdomain) and the QR page
  it leads to were not.
- Installing an offline app from a private gateway after a push, then opening
  it with the network off.

## Known limits carried in the notes

- A delivery receipt means APNs accepted the notification, not that it was
  read or the app installed.
- Bundles are stored in the user's own Worker; anyone holding the download
  link can read the contents.
- `ModuleAvailabilityTests` has six stale cases on `origin/main`; they fail
  on this tree too and are unrelated to this release.
