# "扫码添加服务器" in the home channel menu

The channel menu at the top right of the home screen listed channels only.
Pairing a server lived in 设置 → 推送通道 → 自定义推送, and after a pairing
only a private gateway switched the channel: a relay paired without one said
"已配对，请在推送通道中选择新地址" and left the switch to the user
(2027-01-02).

## What was seen

Read from `SelfHostedPushConfigurationViewController.swift` on main
`e438872`: `scanTapped`, `presentScanner`, `activate`, `confirmPairing` and
`importGatewayDescriptor` were private to that page. In `activate`'s `.ready`
branch a gateway pairing called `PrivateAppPairing.activate`, which selects
the channel; a `requiresPairingToken` pairing without a gateway only showed
the HUD quoted above; a direct relay saved its gateway descriptor inactive
and switched nothing.

## The behaviour now

- The menu lists the channels, a divider, then "扫码添加服务器" with a scan
  icon. The menu's accessibility label names the active channel first.
- The entry runs the flow the settings page uses, now `SelfHostedPushPairing`
  — one piece for both: camera permission, scanner, the confirmation before
  a private gateway is trusted, registration.
- Without a camera (the simulator) or with the camera permission refused, it
  asks for the code to be pasted, as the settings page always did.
- On success the channel of the server just paired is selected, so the card
  shows that server's address; the HUD says "已切换到「<name>」", with
  "，私有推送和应用网关已启用" after a gateway pairing. The switch is
  announced also when that server was paired before and removed since — the
  card redraws on the store's change notification alone, and a switch that
  skipped the already-selected channel left the card on the official channel
  (see "The second pairing" below).
- Managed encrypted push is not a home channel and is not selected.
- The app catalog still does not switch on a direct-relay pairing; only a
  gateway pairing takes it over, as before.

## Verification

Run on 2027-01-02 at commit `8035293` on a borrowed Mac (Xcode 27.2, a
disposable iPhone on the iOS 27.2 simulator, Debug `build-for-testing`, the
three local services from `scripts/services.sh`). The simulator has no
camera, so the UI journey goes through the paste alert the entry falls back
to, against the fixture relay the app serves on `127.0.0.1:18081` under
`WBK_SELF_HOSTED_UI_TEST_FIXTURE=1`.

| Check | Result |
|---|---|
| `DrelTests/SelfHostedPushPairingTests` + `DrelTests/PrivatePushImportTests` | 6 passed, 0 failed |
| `DrelUITests/HomeScanServerTests`, simulator in light mode | 1 passed (25.0 s): the menu offers `home.push.scan-server`; `http://127.0.0.1:18081` pasted into "连接推送服务" and connected; the card reads "自建推送地址" with that server's address and the picker "Simulator Self-hosted" |
| `DrelUITests/VerifyFixesTests/testSelfHostedPushConfigurationPasteEntry`, `…/testManagedEncryptedPushConfigurationPasteEntry` — the settings page, which now runs the same `SelfHostedPushPairing` | 2 passed (55.6 s, 57.0 s) |
| `DrelUITests/HomeScanServerTests` again, the same simulator now in dark mode — the second pairing of one server on one device | 1 passed (22.5 s); before the fix below the second run was 0 passed, 1 failed, four times out of four |
| `DrelUITests/HomeScanServerTests` on main `e438872` with the test file dropped in | 0 passed, 1 failed on `the channel menu must offer the scan entry` |

Screenshots, taken by the tests on that host:

- `drel-scan-server-channel-menu.png` — "✓ 官方 Drel", a divider, "扫码添加服务器" with the scan icon; the same menu on main lists "官方 Drel" only.
- `drel-scan-server-home-switched.png` — the card on "Simulator Self-hosted" and the HUD "已切换到「Simulator Self-hosted」".
- `drel-selfhosted-pairing-ui.png` — the settings page after a pairing through the shared flow: "已切换到「Simulator Self-hosted」".
- The menu and the switched card in dark mode, from the dark run.

### The second pairing

The journey run a second time on one simulator, a minute after the first,
left the card on the official address — four runs, whatever the appearance.
A diagnostic run settled the cause: the journey three times in a row (light,
dark, light) with the host sampling the fixture's port every two seconds and
the test reporting what the alert's field read. The port was listening in
all three and the field read `http://127.0.0.1:18081`; the first passed, the
other two did not. The cause was in `switchToPairedServer`: the channel
store keeps the selection in `UserDefaults`, removing a relay leaves that
selection behind while the card falls back to the official channel, and
pairing the relay again found the selection already naming it, skipped the
switch and posted no notification — the one thing the card redraws on. The
switch is announced every time now; `testPairingAnnouncesTheRelayEvenWhenTheStaleSelectionAlreadyNamesIt`
pins it (relay selected, relay removed, paired again: one notification).

Not verified: a real camera scan and a private-gateway pairing from this
entry on a physical device.

## Reproduce

```sh
xcodebuild test -workspace Drel.xcworkspace -scheme Drel -sdk iphonesimulator \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -only-testing:DrelTests/SelfHostedPushPairingTests \
  -only-testing:DrelTests/PrivatePushImportTests \
  -only-testing:DrelUITests/HomeScanServerTests \
  -only-testing:DrelUITests/VerifyFixesTests/testSelfHostedPushConfigurationPasteEntry \
  -only-testing:DrelUITests/VerifyFixesTests/testManagedEncryptedPushConfigurationPasteEntry
```
