#!/bin/bash
# 收件箱堆积回放时间端到端验证（2026-12-19 用户反馈：APP 关闭期间堆积的推送，
# 打开后全按「打开时刻」排序，而不是各自的到达时刻）。
#
# 链路：安装 Debug 构建 → 终止 App → 按扩展的落盘格式往 App Group 写 3 条记录
# （到达时间分别是 60、59、58 分钟前）→ 再启动 App 走真实的冷启动导入链路 →
# 终止后读 UserDefaults 里的收件箱存储 → 断言每条消息的 receivedAt 是记录里的
# 到达时刻（不是启动时刻），且先后次序与到达次序一致，记录导入后已清掉。
#
# 模拟器不会为 simctl push 拉起 Notification Service Extension（2026-12-19 实测：
# 带 mutable-content 的 3 条推送被 SpringBoard 直接当通知请求收下，扩展进程 0 条
# 日志），所以记录由本脚本按 NotificationService.recordPayload 的格式代写；扩展
# 自己落盘那一步只能真机证明。
#
# 依赖：已构建的模拟器 Debug 产物（默认 /tmp/drel-dd，可用 APP_PATH 覆盖）。
# 用法：bash tools/verify-inbox-replay-simulator.sh [udid]
# 示例：bash tools/verify-inbox-replay-simulator.sh 34E9B7D1-21DA-4CB9-AB25-F72CA0493DC3

set -euo pipefail

UDID="${1:-$(xcrun simctl list devices | sed -n 's/.*(\([A-F0-9-]\{36\}\)) (Booted).*/\1/p' | head -1)}"
APP_PATH="${APP_PATH:-$(find /tmp/drel-dd/Build/Products/Debug-iphonesimulator -maxdepth 1 -name 'Drel.app' 2>/dev/null | head -1)}"
BUNDLE="com.webbridgekit.superapp"
APP_GROUP="group.com.webbridgekit.superapp"
STORE_KEY="SuperCache_Messages"

[[ -n "$UDID" ]] || { echo "FAIL: 没有已启动的模拟器（先 boot 一个，或把 udid 当第一个参数传进来）"; exit 1; }
[[ -n "$APP_PATH" && -d "$APP_PATH" ]] || { echo "FAIL: 未找到 Drel.app（先构建，或用 APP_PATH 指定）"; exit 1; }

RUN="$(date +%s)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl install "$UDID" "$APP_PATH"
# 先前台跑一次，让容器、钥匙串和默认值就位；导入发生在 applicationDidBecomeActive。
xcrun simctl launch "$UDID" "$BUNDLE" >/dev/null
sleep 6

xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null || true
GROUP_DIR="$(xcrun simctl get_app_container "$UDID" "$BUNDLE" groups | awk -v group="$APP_GROUP" '$1 == group { print $NF }')"
if [[ -z "$GROUP_DIR" ]]; then
  echo "FAIL: 没找到 ${APP_GROUP} 的共享容器（simctl get_app_container … groups 没有列出它）"
  echo "Summary: 1 failed, 0 passed."
  exit 1
fi
PENDING_DIR="${GROUP_DIR}/pending_messages"
mkdir -p "$PENDING_DIR"

echo "== 终止 App，写入 3 条一小时前到达的扩展记录 =="
python3 -I - "$PENDING_DIR" "$RUN" > "$WORK/records.txt" <<'PY'
import plistlib, sys, time

directory, run = sys.argv[1], sys.argv[2]
for n, minutes_ago in enumerate((60, 59, 58), start=1):
    delivered_ms = int((time.time() - minutes_ago * 60) * 1000)
    message_id = f"replay-e2e-{run}-{n}"
    record = {
        "title": f"堆积回放 {n}",
        "body": "App 关闭期间到达",
        "messageId": message_id,
        "wbkDeliveredAtMs": delivered_ms,
    }
    with open(f"{directory}/msg-{delivered_ms}.plist", "wb") as handle:
        plistlib.dump(record, handle)
    print(f"{message_id}={delivered_ms}")
PY
PAIRS=()
while IFS='=' read -r ID DELIVERED_MS; do
  PAIRS+=("${ID}=${DELIVERED_MS}")
  echo "   ${ID}：到达于 $(date -r "$((DELIVERED_MS / 1000))" +%H:%M:%S)"
done < "$WORK/records.txt"

OPENED_AT="$(date +%s)"
echo "== 启动 App（$(date -r "$OPENED_AT" +%H:%M:%S)）让它导入 =="
xcrun simctl launch "$UDID" "$BUNDLE" >/dev/null
sleep 8
# UserDefaults 由 cfprefsd 缓存，App 运行中 plist 不落盘：必须先终止再读；
# 终止后落盘仍是异步的，断言那一段会等这次的记录出现（最多 30 秒）。
xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null || true
sleep 1

PREFS="$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)/Library/Preferences/$BUNDLE.plist"
python3 -I - "$PREFS" "$STORE_KEY" "$OPENED_AT" "$PENDING_DIR" "${PAIRS[@]}" <<'PY'
import json, os, plistlib, sys, time

prefs_path, store_key = sys.argv[1], sys.argv[2]
opened_at, pending_dir = int(sys.argv[3]), sys.argv[4]
sent = dict((key, int(value)) for key, value in (pair.split("=") for pair in sys.argv[5:]))

def stored_receive_times():
    try:
        prefs = plistlib.load(open(prefs_path, 'rb'))
    except Exception:
        return {}  # cfprefsd may be rewriting the plist right now
    messages = json.loads(prefs.get(store_key) or b'[]')
    return {m['payload']['id']: 978307200 + m['receivedAt'] for m in messages}  # JSONEncoder: 秒数，2001-01-01 起

# cfprefsd writes the store asynchronously. A fixed sleep read it too early once:
# the records had been consumed but the file was not written yet, so three
# correctly stored messages were reported as missing. Wait for them to land.
received = {}
for _ in range(30):
    received = stored_receive_times()
    if all(message_id in received for message_id in sent):
        break
    time.sleep(1)

def clock(seconds):
    return time.strftime('%H:%M:%S', time.localtime(seconds))

failed = 0
for message_id, delivered_ms in sent.items():
    arrived_at = delivered_ms / 1000
    got = received.get(message_id)
    if got is None:
        print(f"FAIL: {message_id} 没有进收件箱")
        failed += 1
        continue
    drift = abs(got - arrived_at)
    if drift > 0.002 or opened_at - got < 3000:
        print(f"FAIL: {message_id} 到达于 {clock(arrived_at)}，入库时间却是 {clock(got)}（相差 {drift:.1f}s）")
        failed += 1
    else:
        print(f"PASS: {message_id} 到达于 {clock(arrived_at)}，入库时间 {clock(got)}（App 打开于 {clock(opened_at)}）")

order = [received.get(message_id) for message_id in sent]
if None not in order and order == sorted(order) and len(set(order)) == len(order):
    print("PASS: 3 条消息的入库时间与到达先后一致")
else:
    print(f"FAIL: 入库时间没有按到达先后排列：{order}")
    failed += 1

leftover = [name for name in os.listdir(pending_dir) if name.startswith("msg-")]
if not leftover:
    print("PASS: 导入后 App Group 里没有残留记录")
else:
    print(f"FAIL: 导入后 App Group 里还剩 {len(leftover)} 条记录：{leftover}")
    failed += 1

print(f"Summary: {len(sent) + 2 - failed} passed, {failed} failed.")
sys.exit(1 if failed else 0)
PY
