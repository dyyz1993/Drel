# Copy copies the push address

Tapping "复制" on the home card copied the address and then opened the usage
sheet over the confirmation, and that sheet's one copy button copied a sample
command, not the address. It read as "copy did not copy", and there was no
place that visibly copied the address (2027-01-02).

## What was seen

Read from `PWAAppCenterViewController+PushAddress.swift` on main `e438872`:
`copyPushURL()` wrote `pushURL` to the pasteboard, showed "推送地址已复制",
and in the same call presented `PushExampleSheetViewController`. The "…"
menu's "复制完整地址" went through the same method, its "复制推送标识"
copied the key and presented the sheet too, and
`DrelPushChannelConfigurationViewController` did the same for
"复制当前完整地址" and "复制当前推送标识". The sheet's copy button
(`pushExample.copy`) copies `PushExampleCommand.command(...)`: a curl line,
or an MCP client config.

## The behaviour now

- Home card: "复制" writes the address and stops, with a success haptic and
  "推送地址已复制". Tapping the address copies it as well.
- The "…" menu: "复制完整地址" and "复制推送标识" copy and stop; "使用示例"
  opens the sheet.
- Channel page (设置 → 推送通道): the two copy buttons copy and stop;
  "查看当前地址的使用示例" opens the sheet.
- The sheet shows the full address above the samples with a "复制地址"
  button of its own; the sample button is named "复制命令".
- An address that is not registered stays hidden and cannot be copied
  (issue #128); nothing here changes that.

## Verification

Run on 2027-01-02 at commit `d62b2d1` on a borrowed Mac (Xcode 27.2, a
disposable iPhone on the iOS 27.2 simulator, Debug `build-for-testing`, the
three local services from `scripts/services.sh`). The home card runs on the
`initial-ready` fixture with the identity `official_test_identity_0123456789abcdef`;
the channel page follows the real registration flag, so its test goes
through `ready` and taps "启用通知" first.

The tests read the pasteboard's change count only — reading its string from
the test runner raises the system's paste prompt and blocks the run — so
what landed on the pasteboard was read by the host, which sampled
`xcrun simctl pbpaste` every two seconds while the tests ran. The
confirmation HUD is in the screenshots, not in the assertions: it leaves
after 1.5 s and an accessibility snapshot of the app answers with the state
at the end of a good second, so a lookup begun after the tap answered after
the HUD was gone whenever the usage sheet was up.

| Check | Result |
|---|---|
| `DrelUITests/PushAddressCopyTests` | 4 passed, 0 failed (32.8 s, 10.7 s, 21.1 s, 10.0 s) |
| The host's pasteboard samples during the run | `https://api.drel.app/official_test_identity_0123456789abcdef` seen; `official_test_identity_0123456789abcdef` seen |
| `DrelTests/PushExampleCommandTests` | 9 passed, 0 failed |
| `testCopyButtonCopiesTheAddressAndOpensNothing`, `testManageMenuCopiesPlainAndKeepsTheUsageSheetBehindItsOwnEntry` with the simulator in dark mode | 2 passed (10.2 s, 20.4 s) |
| The usage sheet through the debug launch entry (`--show-push-example-sheet=post`), light and dark | before: no address, one button "复制"; after: the address line, "复制地址", "复制命令" |
| The same tests on main `e438872`, the test file dropped in | 0 passed, 4 failed, each where expected: `the usage sheet must not open on copy`, `the usage sheet needs an entry of its own` (the menu, the channel page), the address tap writes nothing, the sheet has no `pushExample.copyAddress` |

Screenshots, taken by the tests on that host (light, then the same in dark):

- `drel-push-copy-home-copy-confirmed.png` — after "复制": the HUD "推送地址已复制" over the home card, no sheet. On main the same moment shows the usage sheet over the card.
- `drel-push-copy-manage-menu.png` — "复制完整地址", "复制推送标识", "使用示例", "重新生成推送地址", "取消". On main there is no "使用示例".
- `drel-push-copy-usage-sheet.png`, `drel-push-copy-sheet-copy-confirmed.png` — the sheet with the address line and "复制地址", and the HUD after it.
- `drel-push-copy-channel-page.png`, `drel-push-copy-channel-copy-confirmed.png` — 设置 → 推送通道 with "查看当前地址的使用示例", and the HUD "已复制 官方 Drel 的完整地址" after its copy button.
- `drel-push-copy-channel-sheet-copy-confirmed.png` — the sheet opened from the channel page, its "复制地址" tapped.

Not verified: a physical device.

## Reproduce

```sh
xcodebuild test -workspace Drel.xcworkspace -scheme Drel -sdk iphonesimulator \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -only-testing:DrelUITests/PushAddressCopyTests \
  -only-testing:DrelTests/PushExampleCommandTests
```
