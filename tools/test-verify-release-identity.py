#!/usr/bin/env python3
"""Prove the Store launch and bluetooth cases of ``verify-release-identity.py`` without a build.

The identity gate reads the Store allowlist from source. ``bluetooth`` is
the one action a helper adds, so the gate counts it only when the shipped
configuration compiles the helper, the AppDelegate branch that ships calls
it, and the call comes after the allowlist assignment. These cases pin that
contract — and the flag-gated ``insert`` / ``formUnion`` lines it already
read — against small Swift snippets, so a parser change cannot loosen them
silently.

Usage:
    python3 tools/test-verify-release-identity.py
"""

from __future__ import annotations

import importlib.util
import pathlib
import sys
from unittest.mock import patch

ROOT = pathlib.Path(__file__).resolve().parent.parent
SPEC = importlib.util.spec_from_file_location(
    "verify_release_identity", ROOT / "tools" / "verify-release-identity.py"
)
assert SPEC and SPEC.loader
gate = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(gate)

CALL = "        DrelBluetoothAction.allowlistIfEnabled()\n"
ASSIGN = "        WebBridgeHostCapabilityPolicy.nativeActionAllowlist = [\n"
INSERT = '        WebBridgeHostCapabilityPolicy.nativeActionAllowlist?.insert("bluetooth")\n'

HELPER_SOURCE = (
    "import Foundation\n"
    "import WebBridgeKit\n"
    "\n"
    "enum DrelBluetoothAction {\n"
    "    static func allowlistIfEnabled() {\n"
    "        #if DREL_183_BLUETOOTH\n"
    + INSERT
    + "        // Release-verification probe (grepped by the archive gate); inert without the launch argument.\n"
    '        if ProcessInfo.processInfo.arguments.contains("--wbk-bluetooth-allowlist-probe") { NSLog("drel.action.bluetooth.allowlisted") }\n'
    "        #endif\n"
    "    }\n"
    "}\n"
)

# The shape of the real AppDelegate branch, trimmed to what the gate reads.
# Placeholders are replaced rather than formatted: Swift braces would collide.
APP_DELEGATE_SOURCE = """final class AppDelegate {
    func configure() {
        #if DREL_CONTAINER_ONLY && !DREL_V2_MANAGED_ACTIONS_ONLY
        WebBridgeHostCapabilityPolicy.containerOnlyOverride = true
        WebBridgeHostCapabilityPolicy.nativeActionAllowlist = nil
        #elseif DREL_V2_MANAGED_ACTIONS_ONLY
        WebBridgeHostCapabilityPolicy.containerOnlyOverride = false
@@ASSIGN@@            "haptic", "vibrate", "share", "fullscreen",
            "clipboard", "getLocation", "addToHomeScreen", "sensors", "getCapabilities"
        ]
        #if DREL_151_MICROPHONE || DREL_152_MICROPHONE
        WebBridgeHostCapabilityPolicy.nativeActionAllowlist?.insert("audioLevel")
        #endif
        #if DREL_158_MEDIA_PICK
        WebBridgeHostCapabilityPolicy.nativeActionAllowlist?.formUnion(["pickImage", "pickVideo"])
        #endif
        #if DREL_159_SCREEN_CAPTURE
        WebBridgeHostCapabilityPolicy.nativeActionAllowlist?.insert("captureScreenshot")
        #endif
@@CALL@@        WebBrowserManager.shared.webGrantsPresenter = nil
        #else
        WebBridgeHostCapabilityPolicy.nativeActionAllowlist = nil
@@ELSE_CALL@@        #endif
    }
}
"""

SHIPPED = {
    "DREL_CONTAINER_ONLY",
    "DREL_RELEASE_MINIMAL_SETTINGS",
    "DREL_V2_MANAGED_ACTIONS_ONLY",
    "DREL_151_MICROPHONE",
    "DREL_158_MEDIA_PICK",
    "DREL_159_SCREEN_CAPTURE",
    "DREL_183_BLUETOOTH",
}


def delegate_source(call: str, else_call: str, assign: str = ASSIGN) -> str:
    return (
        APP_DELEGATE_SOURCE.replace("@@ASSIGN@@", assign)
        .replace("@@CALL@@", call)
        .replace("@@ELSE_CALL@@", else_call)
    )


def allowlist(
    call: str = CALL,
    else_call: str = "",
    helper: str = HELPER_SOURCE,
    enabled: set[str] = SHIPPED,
) -> tuple[set[str], str, str]:
    return gate.store_allowlist(enabled, [delegate_source(call, else_call)], helper)


def main() -> int:
    failures: list[str] = []

    def case(name: str, condition: bool, detail: str = "") -> None:
        status = "ok" if condition else "FAIL"
        print(f"  [{status}] {name}" + (f" — {detail}" if detail and not condition else ""))
        if not condition:
            failures.append(name)

    # Store builds must observe message deletion, even with the demo fixtures disabled.
    flags = gate.parse_config_conditions(gate.PROJECT_YML.read_text(encoding="utf-8"))["Drel15Release"]
    launch = gate.APP_DELEGATE.read_text(encoding="utf-8").split("didFinishLaunchingWithOptions launchOptions:", 1)[1]
    launch = launch.split("runLaunchFixturesIfRequested()", 1)[0]
    case(
        "Store launch registers stored-content cleanup exactly once",
        sum(line.strip() == "DrelStoredContent.followMessages()" for _, line in gate.compiled_lines(launch, flags)) == 1,
    )

    # Old tags contain all policy code in AppDelegate.swift. Splitting the
    # launch code must not make a tagged build inherit new working-tree rules.
    historical_delegate = delegate_source("", "").replace('"haptic"', '"oldAction"')
    tag_files = {
        "refs/tags/v1.0.0+1": "historical",
        "v1.0.0+1:SuperApp/Sources/AppDelegate.swift": historical_delegate,
    }
    with patch.object(gate, "run_git", side_effect=lambda args: tag_files.get(args[-1], "")):
        released = gate.released_tree_sources("1.0.0", "1")
    actions, _, _ = gate.store_allowlist(SHIPPED, released.get("allowlist"), released.get("helper", ""))
    case(
        "a historical app delegate is read from its own tag without today's helper",
        "oldAction" in actions and "haptic" not in actions and "bluetooth" not in actions,
        f"actions={sorted(actions)}",
    )

    actions, source, problem = allowlist()
    case(
        "shipped configuration counts bluetooth and names the helper file",
        "bluetooth" in actions and source.endswith(gate.BLUETOOTH_ACTION_RELATIVE),
        f"actions={sorted(actions)} source={source}",
    )
    case(
        "no problem reported when the call is in place after the assignment",
        problem == "",
        problem,
    )
    case(
        "the flag-gated insert / formUnion lines are still read",
        {"audioLevel", "pickImage", "pickVideo", "captureScreenshot"} <= actions,
        f"actions={sorted(actions)}",
    )

    actions, _, problem = allowlist(call="        // " + CALL)
    case(
        "call commented out: bluetooth is not counted and the reason says so",
        "bluetooth" not in actions and "never calls allowlistIfEnabled()" in problem,
        f"actions={sorted(actions)} problem={problem!r}",
    )

    moved = delegate_source(call="", else_call="", assign=CALL + ASSIGN)
    actions, _, problem = gate.store_allowlist(SHIPPED, [moved], HELPER_SOURCE)
    case(
        "call moved before the assignment: not counted, reason names the order",
        "bluetooth" not in actions
        and "before the allowlist assignment at line" in problem
        and f"AppDelegate.swift:{moved[:moved.index(CALL)].count(chr(10)) + 1}" in problem,
        f"actions={sorted(actions)} problem={problem!r}",
    )

    actions, _, problem = allowlist(helper=HELPER_SOURCE.replace(INSERT, "", 1))
    case(
        "helper insert removed: not counted and nothing to report (the flag is not visible)",
        "bluetooth" not in actions and problem == "",
        f"actions={sorted(actions)} problem={problem!r}",
    )

    actions, _, problem = allowlist(enabled=SHIPPED - {"DREL_183_BLUETOOTH"})
    case(
        "flag off: not counted, nothing to report",
        "bluetooth" not in actions and problem == "",
        f"actions={sorted(actions)} problem={problem!r}",
    )

    actions, _, problem = allowlist(call="", else_call=CALL)
    case(
        "call only in the branch that does not ship: not counted, reason says never calls",
        "bluetooth" not in actions and "never calls allowlistIfEnabled()" in problem,
        f"actions={sorted(actions)} problem={problem!r}",
    )

    actions, source, problem = allowlist(helper="")
    case(
        "a release tag without the helper file: not counted, source does not name it",
        "bluetooth" not in actions
        and problem == ""
        and not source.endswith(gate.BLUETOOTH_ACTION_RELATIVE),
        f"actions={sorted(actions)} source={source}",
    )

    actions, _, _ = allowlist(enabled={"DREL_V2_MANAGED_ACTIONS_ONLY", "DREL_183_BLUETOOTH"})
    case(
        "other flags off: only the literal list and bluetooth",
        actions
        == {
            "haptic",
            "vibrate",
            "share",
            "fullscreen",
            "clipboard",
            "getLocation",
            "addToHomeScreen",
            "sensors",
            "getCapabilities",
            "bluetooth",
        },
        f"actions={sorted(actions)}",
    )

    case(
        "the public copy may claim bluetooth once the build offers it",
        bool(gate.CLAIM_ACTIONS.get("bluetooth", set()) & {"bluetooth"})
        and gate.claims_capability("「SDK 体验室」新增蓝牙卡片", "蓝牙"),
    )
    case(
        "the real helper source still matches what these cases assume",
        INSERT.strip()
        in (ROOT / gate.BLUETOOTH_ACTION_RELATIVE).read_text(encoding="utf-8")
        and CALL.strip() in (ROOT / gate.APP_DELEGATE_RELATIVE).read_text(encoding="utf-8"),
    )

    print()
    if failures:
        print(f"FAIL: {len(failures)} of the Store launch and allowlist cases failed: {failures}")
        return 1
    print("PASS: all Store launch and bluetooth allowlist cases hold.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
