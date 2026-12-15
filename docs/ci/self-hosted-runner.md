# Drel Self-Hosted Runner

Drel uses one repository-scoped GitHub Actions runner on `<runner-host>`:

| Field | Value |
|---|---|
| Runner | `<runner-name>` |
| Labels | `self-hosted`, `macOS`, `ARM64`, `drel-ios` |
| Install directory | `~/runners/actions-runner-drel` |
| LaunchAgent | `<launchagent-name>` |
| Work directory | `~/runners/actions-runner-drel/_work` |

The runner is intentionally separate from other project runners and accepts at
most one job at a time.

The LaunchAgent is configured with the local HTTP proxy on `<proxy-host>:<proxy-port>`.
This only applies to the runner process; local and private-network addresses are
excluded.

## Current Status (2026-12-14)

Now that the repository is public, **all standard workflows run on GitHub-hosted
runners** (free on public repositories):

- `ci.yml`, `design-lint.yml`, `architecture-lint.yml`, `ci-fork.yml`, and
  `build-ipa.yml` run on `xcode-27` (arm64, Xcode 27.2, iOS 27.x simulators).
- `deploy-drel-api-proxy.yml` runs on `ubuntu-latest`.
- `build-ipa.yml` signs inside an ephemeral keychain from
  `BUILD_CERTIFICATE_BASE64` / `P12_PASSWORD` and fetches the active App Store
  provisioning profiles at run time via App Store Connect API (`ASC_KEY_P8`,
  `ASC_KEY_ID`, `ASC_ISSUER`).

This self-hosted runner is retained only as an optional fallback (`self-hosted-smoke.yml`).

## Usage

If you need to target the self-hosted runner explicitly:

```yaml
runs-on: [self-hosted, macOS, ARM64, drel-ios]
```

## Required Repository Secrets

- `BUILD_CERTIFICATE_BASE64`
- `P12_PASSWORD`
- `KEYCHAIN_PASSWORD`
- `ASC_KEY_P8`
- `ASC_KEY_ID`
- `ASC_ISSUER`

The framework repository is public, so the workflows clone it anonymously and
need no framework secret. Set `WEBK_FRAMEWORK_TOKEN` only when the framework
has to come from a private fork.

## Operations

```bash
launchctl list | grep <launchagent-name>
~/runners/actions-runner-drel/svc.sh status
tail -100 ~/Library/Logs/<launchagent-name>/stdout.log
tail -100 ~/Library/Logs/<launchagent-name>/stderr.log
```

Restart only the Drel runner:

```bash
launchctl kickstart -k "gui/$(id -u)/<launchagent-name>"
```

## Boundaries

- Do not accept untrusted pull-request code on this runner.
- Keep one concurrent Xcode job; do not register it as a generic all-repository
  runner.
- TestFlight upload is automated. App Store review submission and Apple review
  remain explicit external release decisions.
- The runner is not a clean VM. The signing step uses an ephemeral keychain, and
  workflows must not rely on or modify the user's default keychain search list.
