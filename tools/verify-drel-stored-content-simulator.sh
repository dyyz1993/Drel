#!/bin/bash
# Stored push content end to end on the simulator (ADR-0008).
#
# 链路：起一个真的 Go 中继（本机回环、假 APNs 钥匙，只用来通过就绪检查）→
# 脚本替这台「手机」配对（生成 X25519 身份、登记、拿到 reader 令牌），把配置、
# 私钥和所选通道写进 App 的默认值 → 中继存四条长内容（Markdown / 网页 /
# 应用包 / 一条先不打开的 Markdown）→ 四条只带引用的通知交给 App 在启动时
# 用前台收通知的同一套映射存进收件箱 → UI 测试逐条打开：详情页从网关取回、
# 解密、渲染；中继停掉后，没取过的提示需要联网并可重试，取过的从缓存打开。
#
# 为什么不用 simctl push：被 xcodebuild test 重装过的 App，simctl push 在前台
# 不再触发 willPresent（见 verify-drel-activation-simulator.sh 的注释）；
# 配对走 UI 的用例已有（VerifyFixesTests），这里把配对状态直接种进去。
#
# 同步方式：UI 测试往模拟器剪贴板写标记（DREL_E2E:RELAY_OFF / RELAY_ON），
# 本脚本轮询 `simctl pbpaste`，据此停/起中继。
#
# 依赖：已构建的模拟器测试产物（DD，默认 /tmp/drel-dd，缺则先 build-for-testing）、
# 已启动的模拟器、Go、openssl、python3、node。
# 用法：bash tools/verify-drel-stored-content-simulator.sh [UDID]
set -uo pipefail

UDID="${1:-$(xcrun simctl list devices | sed -n 's/.*(\([A-F0-9-]\{36\}\)) (Booted).*/\1/p' | head -1)}"
DD="${DD:-/tmp/drel-dd}"
PORT="${DREL_E2E_PORT:-18090}"
BUNDLE="com.webbridgekit.superapp"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/drel-stored-content-e2e.XXXXXX")"
REPORT_DIR="$ROOT/build/reports/stored-content-e2e/$(date +%Y%m%d-%H%M%S)"
SHOTS="$WORK/captures"
export TEST_RUNNER_DREL_STORED_CAPTURE_PATH="$SHOTS"
RELAY_PID=""
XCODE_PID=""
MARKER=""
FAIL=0
PASS=0

[[ -n "$UDID" ]] || { echo "FAIL: 未找到已启动的模拟器（先 boot 一个，或传入 UDID）"; exit 1; }
mkdir -p "$SHOTS" "$REPORT_DIR"

cleanup() {
  [[ -n "$XCODE_PID" ]] && kill "$XCODE_PID" 2>/dev/null
  relay_stop
  wait 2>/dev/null
  rm -rf "$WORK"
}
trap cleanup EXIT

relay_start() {
  DREL_LISTEN_ADDR="127.0.0.1:$PORT" \
  DREL_SELF_HOSTED_PUBLIC_BASE_URL="http://127.0.0.1:$PORT" \
  DREL_ALLOW_HTTP=1 \
  DREL_DATA_DIR="$WORK/data" \
  DREL_SELF_HOSTED_NAME="Drel Stored Content E2E" \
  APNS_KEY_ID="E2EKEY" APNS_TEAM_ID="E2ETEAM" APNS_TOPIC="$BUNDLE" APNS_ENVIRONMENT="sandbox" \
  APNS_KEY_PATH="$WORK/apns-test-key.p8" \
    "$WORK/drel-selfhosted" >> "$WORK/relay.log" 2>&1 &
  RELAY_PID=$!
  for _ in $(seq 1 40); do
    if curl -fsS "http://127.0.0.1:$PORT/health" 2>/dev/null | /usr/bin/grep -q '"apnsReady":true'; then return 0; fi
    sleep 0.25
  done
  echo "FAIL: Go 中继没有就绪"; tail -5 "$WORK/relay.log"; return 1
}

relay_stop() {
  [[ -n "$RELAY_PID" ]] || return 0
  kill "$RELAY_PID" 2>/dev/null
  wait "$RELAY_PID" 2>/dev/null
  RELAY_PID=""
}

check() { # name condition
  if eval "$2"; then echo "PASS: $1"; PASS=$((PASS + 1)); else echo "FAIL: $1"; FAIL=$((FAIL + 1)); fi
}

echo "== 1/5 构建 Go 中继"
(cd "$ROOT/Server/native" && go build -o "$WORK/drel-selfhosted" .) || { echo "FAIL: go build"; exit 1; }
# APNs 钥匙只是为了让 /health 报告就绪；中继从不联系 Apple。
openssl ecparam -genkey -name prime256v1 -noout 2>/dev/null | openssl pkcs8 -topk8 -nocrypt -out "$WORK/apns-test-key.p8" 2>/dev/null
relay_start || exit 1

echo "== 2/5 测试产物与 App 容器"
if [[ ! -d "$DD/Build/Products/Debug-iphonesimulator/DrelUITests-Runner.app" ]]; then
  echo "   没有 $DD 下的测试产物，先 build-for-testing"
  xcodebuild build-for-testing -workspace "$ROOT/Drel.xcworkspace" -scheme Drel -sdk iphonesimulator \
    -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$DD" -quiet > "$WORK/build.log" 2>&1 \
    || { echo "FAIL: build-for-testing"; tail -20 "$WORK/build.log"; exit 1; }
fi
# 种配对状态需要 App 的数据容器；没装就先装（这里不依赖 simctl push，重装无妨）。
if ! xcrun simctl get_app_container "$UDID" "$BUNDLE" data >/dev/null 2>&1; then
  xcrun simctl install "$UDID" "$DD/Build/Products/Debug-iphonesimulator/Drel.app"
fi
xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null
CONTAINER="$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)"
DOMAIN="$CONTAINER/Library/Preferences/$BUNDLE"

echo "== 3/5 替这台手机配对：身份、登记、reader 令牌"
IDENTITY="$(node --input-type=module -e '
const pair = await crypto.subtle.generateKey("X25519", true, ["deriveBits"]);
const jwk = await crypto.subtle.exportKey("jwk", pair.privateKey);
const raw = Buffer.from(await crypto.subtle.exportKey("raw", pair.publicKey)).toString("base64url");
console.log(JSON.stringify({ private: jwk.d, public: raw }));
')"
PRIVATE="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["private"])' "$IDENTITY")"
PUBLIC="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["public"])' "$IDENTITY")"
DEVICE_KEY="$(node -e 'process.stdout.write(require("crypto").randomBytes(18).toString("base64url"))')"
TICKET="$(curl -sS -m 10 -X POST "http://127.0.0.1:$PORT/self-hosted/pairings" | python3 -c 'import json,sys; print(json.load(sys.stdin)["pairingToken"])')"
REGISTERED="$(curl -sS -m 10 -X POST "http://127.0.0.1:$PORT/self-hosted/register" -H 'Content-Type: application/json' \
  --data "{\"pairingToken\":\"$TICKET\",\"deviceToken\":\"stored-content-e2e-device-token\",\"deviceKey\":\"$DEVICE_KEY\",\"encryptionPublicKey\":\"$PUBLIC\",\"platform\":\"ios\",\"appVersion\":\"e2e\"}")"
READER="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1]).get("reader", ""))' "$REGISTERED")"
check "登记拿到 reader 令牌（${#READER} 字符，应为 43）" '[[ ${#READER} == 43 ]]'
[[ ${#READER} == 43 ]] || { echo "FAIL: 登记响应没有有效读取令牌"; exit 1; }
# App 在 UI 测试模式下把身份私钥和自托管配置都放在标准默认值里；通道选中项决定收件箱显示哪一段。
# `defaults write -data` 对长十六进制会判成多余参数，所以整份 plist 走 `defaults import`（按键合并，经 cfprefsd）。
python3 - "$WORK/seed-prefs.plist" "$DEVICE_KEY" "$READER" "$PRIVATE" "$PORT" <<'PY'
import base64, json, plistlib, sys
path, device_key, reader, private, port = sys.argv[1:6]
padded = private + "=" * ((4 - len(private) % 4) % 4)
configuration = {
    "name": "Drel Stored Content E2E", "serverURL": "http://127.0.0.1:" + port,
    "registrationPath": "/self-hosted/register", "pairingPath": "/self-hosted/pairings",
    "deviceKey": device_key, "relayKind": "self-hosted-direct", "readerToken": reader,
}
plistlib.dump({
    "drel.selfhosted-push.configuration.v1": json.dumps(configuration).encode("utf-8"),
    "drel.selfhosted-push.x25519-private-key.ui-testing": base64.urlsafe_b64decode(padded),
    "drel.push-channel.selected.v1": "drel.selfhosted.http://127.0.0.1:" + port,
}, open(path, "wb"))
PY
xcrun simctl spawn "$UDID" defaults import "$DOMAIN" "$WORK/seed-prefs.plist"
SEEDED_TYPE="$(xcrun simctl spawn "$UDID" defaults read-type "$DOMAIN" "drel.selfhosted-push.x25519-private-key.ui-testing" 2>/dev/null || true)"
check "配对状态写进 App 默认值（配置、私钥、所选通道；私钥类型：${SEEDED_TYPE}）" '[[ "$SEEDED_TYPE" == *"is data"* ]]'

echo "== 4/5 存四条长内容，写四条只带引用的通知"
cat > "$WORK/a.md" <<'MD'
# 周报 E2E A

这一段来自真实的 Go 中继：通知里只有一个引用，正文是打开消息时才取回的。

## 本周

- 推送长内容：网关存密文，通知带引用，手机点开再拉。
- MARKDOWN-BODY-E2E-A：看到这一行，说明 Markdown 已经从网关取回并解密渲染。

## 数据

| 项目 | 数值 |
| --- | --- |
| 通知大小 | 不到 1 KB |
| 正文大小 | 约 5 KB |
MD
python3 - "$WORK/a.md" <<'PY'
import sys
path = sys.argv[1]
text = open(path, encoding="utf-8").read()
text += "\n\n" + ("补充说明：这里是为了超过一条通知的 4 KB 上限而重复的段落，验证长内容确实走的是网关而不是通知。\n\n" * 28)
open(path, "w", encoding="utf-8").write(text)
PY
cat > "$WORK/b.html" <<'HTML'
<!doctype html><html lang="zh"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<style>body{font-family:system-ui;margin:0;padding:24px;color:#111525}h1{font-size:22px}code{background:#eef1f8;padding:2px 6px;border-radius:6px}</style></head>
<body><h1>HTML-BODY-E2E-B</h1><p>这一页是一整份 HTML，随 <code>content.kind = "html"</code> 推送，由网关封好、点开时取回。</p>
<p>它和 Markdown 走同一个详情页网页视图；链接会在应用内浏览器打开。</p></body></html>
HTML
cat > "$WORK/c.html" <<'HTML'
<!doctype html><html lang="zh"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<link rel="stylesheet" href="assets/style.css"></head><body><h1>应用包 E2E C</h1>
<p>PACKAGE-BODY-E2E-C：这一页来自推送的 zip 包，解包后从包内目录加载，样式表来自 <code>assets/style.css</code>。</p>
<p>绿色背景来自 <code>assets/style.css</code>：包内资源能跟着页面一起加载。</p></body></html>
HTML
cat > "$WORK/d.md" <<'MD'
# 周报 E2E D

MARKDOWN-BODY-E2E-D：这条内容在网关停掉之后才第一次打开，所以先看到「需要联网查看」，网关恢复后点重试才出现。
MD
python3 - "$PORT" "$DEVICE_KEY" "$WORK" "$SHOTS/seed.json" <<'PY'
import base64, io, json, sys, urllib.request, zipfile
port, key, work, seed = sys.argv[1:5]
def read(name):
    return open("%s/%s" % (work, name), encoding="utf-8").read()
items = [
    ("a", "周报 E2E A", "点开查看", "e2e-a", {"kind": "markdown", "markdown": read("a.md")}),
    ("b", "网页 E2E B", "点开查看", "e2e-b", {"kind": "html", "html": read("b.html")}),
    ("d", "周报 E2E D", "点开查看", "e2e-d", {"kind": "markdown", "markdown": read("d.md")}),
]
buffer = io.BytesIO()
with zipfile.ZipFile(buffer, "w", zipfile.ZIP_DEFLATED) as archive:
    archive.writestr("index.html", read("c.html"))
    archive.writestr("assets/style.css", "body{font-family:system-ui;margin:24px;background:#e6f4ea;color:#14532d}"
                                       "h1{color:#166534}code{background:#cfe8d6;padding:2px 6px;border-radius:6px}")
items.append(("c", "应用包 E2E C", "打开", "e2e-c",
              {"kind": "package", "package": base64.b64encode(buffer.getvalue()).decode("ascii")}))
seeded = []
for name, title, body, message_id, content in items:
    request = urllib.request.Request(
        "http://127.0.0.1:%s/self-hosted/content" % port,
        data=json.dumps({"deviceKey": key, "content": content}).encode("utf-8"),
        headers={"Content-Type": "application/json"}, method="POST")
    answer = json.load(urllib.request.urlopen(request, timeout=20))
    seeded.append({
        "title": title, "body": body, "messageId": message_id, "contentRef": answer["contentRef"],
        "drelSourceChannel": "drel.selfhosted.http://127.0.0.1:" + port,
    })
    print("   存好 %s → %s" % (name, answer["contentRef"]["id"]))
json.dump(seeded, open(seed, "w"), ensure_ascii=False)
PY
SEEDED="$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))))' "$SHOTS/seed.json" 2>/dev/null || echo 0)"
check "四条内容存进中继、四条通知写进 seed.json（${SEEDED} 条）" '[[ "$SEEDED" == 4 ]]'
[[ "$SEEDED" == 4 ]] || { echo "FAIL: 存内容或写 seed.json 失败"; exit 1; }

echo "== 5/5 跑 UI 测试，按标记停/起中继"
# 模拟器剪贴板在 App 重装后仍在：上一轮测试留下的标记不能当成本轮的，先清空。
printf '' | xcrun simctl pbcopy "$UDID"
LEFTOVER="$(xcrun simctl pbpaste "$UDID" 2>/dev/null | tr -d '\r\n')"
check "开跑前模拟器剪贴板是空的（上一轮的标记不串场）" '[[ -z "$LEFTOVER" ]]'
[[ -z "$LEFTOVER" ]] || { echo "FAIL: 剪贴板未清空，中继会被误停"; exit 1; }
xcodebuild test-without-building -workspace "$ROOT/Drel.xcworkspace" -scheme Drel \
  -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$DD" \
  -only-testing:DrelUITests/StoredContentUITests > "$WORK/xcodebuild.log" 2>&1 &
XCODE_PID=$!
deadline=$((SECONDS + 420))
while kill -0 "$XCODE_PID" 2>/dev/null; do
  if (( SECONDS > deadline )); then echo "FAIL: UI test timed out"; exit 1; fi
  current="$(xcrun simctl pbpaste "$UDID" 2>/dev/null | tr -d '\r\n')"
  if [[ "$current" == "DREL_E2E:DARK" && "$MARKER" != "$current" ]]; then
    MARKER="$current"; xcrun simctl ui "$UDID" appearance dark || exit 1
  elif [[ "$current" == "DREL_E2E:LIGHT" && "$MARKER" != "$current" ]]; then
    MARKER="$current"; xcrun simctl ui "$UDID" appearance light || exit 1
  elif [[ "$current" == "DREL_E2E:RELAY_OFF" && "$MARKER" != "$current" ]]; then
    MARKER="$current"; relay_stop; echo "   中继已停"
  elif [[ "$current" == "DREL_E2E:RELAY_ON" && "$MARKER" != "$current" ]]; then
    MARKER="$current"; relay_start && echo "   中继已起"
  elif [[ "$current" == "DREL_E2E:DONE" ]]; then
    MARKER="$current"
  fi
  sleep 2
done
wait "$XCODE_PID"; XCODE_STATUS=$?; XCODE_PID=""

/usr/bin/grep -E "Test Case .* (passed|failed)|error:|Executed" "$WORK/xcodebuild.log" | tail -12 | tee "$REPORT_DIR/xcodebuild-summary.txt"
cp "$WORK/xcodebuild.log" "$WORK/relay.log" "$SHOTS/seed.json" "$REPORT_DIR/" 2>/dev/null
if [[ -d "$SHOTS" ]]; then cp "$SHOTS"/*.png "$REPORT_DIR/" 2>/dev/null; fi
check "UI 测试 StoredContentUITests 通过（xcodebuild 退出码 ${XCODE_STATUS}）" '[[ $XCODE_STATUS == 0 ]]'
for name in 02-html 03-package-card 03b-package-card-dark 04-package-page 05-markdown 05b-markdown-dark 06-offline 06b-offline-dark 07-retried 08-cached-offline; do
  check "截图 $name" '[[ -f "$SHOTS/'"$name"'.png" ]]'
done
check "中继日志里没有 APNs 发送（没有通知经 Apple）" '! /usr/bin/grep -q "APNs" "$WORK/relay.log"'
rm -rf "$SHOTS"
echo "报告：$REPORT_DIR"
if (( FAIL )); then echo "Summary: $PASS passed, $FAIL failed"; exit 1; fi
echo "Summary: $PASS passed, 0 failed"
