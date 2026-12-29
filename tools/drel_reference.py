"""Build the bilingual Bridge reference from the real SDK Lab catalog."""

from __future__ import annotations

import hashlib
import html
import json
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LAB = ROOT / "SuperApp/Sources/Views/SDKLab"
TOOLS = ROOT / "tools/reference"
SITE = ROOT / "docs/site"
CATALOG = SITE / "docs/bridge/catalog.json"
COPY = TOOLS / "bridge.json"
SWIFT = [TOOLS / "Export.swift"] + [
    LAB / f"SDKLab{name}.swift"
    for name in ("Catalog", "Catalog+Media", "Catalog+Bluetooth", "Presentation", "JSONNumberFormat")
]
SCOPES = {"appSession", "always"}
ACCESS = SCOPES | {"capability", "module", "query", "runtime"}


def require_same(expected, actual, label):
    missing, extra = set(expected) - set(actual), set(actual) - set(expected)
    if missing or extra:
        raise ValueError(f"{label}: missing {sorted(missing)}, unexpected {sorted(extra)}")


def native_actions():
    """Union of Store actions including those gated on build flags."""
    paths = ["AppDelegate.swift", "Configuration/DrelBluetoothAction.swift"]
    source = "\n".join((ROOT / "SuperApp/Sources" / path).read_text() for path in paths)
    blocks = re.findall(r'nativeActionAllowlist\s*=\s*\[([^\]]+)\]', source)
    blocks += re.findall(r'nativeActionAllowlist\?\.(?:insert|formUnion)\(([^)]+)\)', source)
    return set(re.findall(r'"([a-zA-Z][\w-]*)"', "\n".join(blocks)))


def check_scopes(copy, framework, switch_cases):
    policy = framework / "Sources/Runtime/HTMLAppBridgeCapabilityPolicy.swift"
    actions = {}
    for label, body in switch_cases(policy, "func controlledAction(for action: String)"):
        case = re.search(r'return \.(\w+)', body)
        if not case:
            raise ValueError(f"cannot read controlled action for {label}")
        actions[case.group(1)] = label.strip('"')
    expected = {}
    for label, body in switch_cases(policy, "func isGrantBasedAction(_ action: HTMLAppControlledAction)"):
        grant = re.search(r'return (true|false)', body)
        if not grant:
            raise ValueError(f"cannot read grant scope for {label}")
        for case in re.findall(r'\.(\w+)', label):
            if case not in actions:
                raise ValueError(f"missing controlled action mapping for {case}")
            expected[actions[case]] = "always" if grant.group(1) == "true" else "appSession"
    require_same(actions.values(), expected, "framework scopes")
    declared = {key: value["access"] for key, value in copy.items() if value["access"] in SCOPES}
    require_same(expected, declared, "Manifest v2 actions")
    for key, value in expected.items():
        if value != declared[key]:
            raise ValueError(f"{key}: expected {value}, got {declared[key]}")


def swift_catalog(digest):
    if not shutil.which("swiftc"):
        # Static hosting can check the committed export without installing Swift.
        old = json.loads(CATALOG.read_text()) if CATALOG.is_file() else {}
        if old.get("swiftSHA256") != digest:
            raise ValueError("Swift catalog changed. Run the reference build with swiftc on PATH.")
        print("reference  checking unchanged Swift inputs against committed export")
        return [item["swift"] for item in old["interfaces"]]
    with tempfile.TemporaryDirectory(prefix="drel-reference-") as directory:
        binary = Path(directory) / "export"
        subprocess.run(["swiftc", *SWIFT, "-o", binary], check=True)
        return json.loads(subprocess.check_output([binary]))


def english(value):
    for zh, en in [
        (" 系列", " series"), (" 起有记录", " (documented)"), (" 起", "+"),
        ("最早版本待核实", "Check host support"), ("隔离 QA 已验证", "Verified in QA"),
        ("独立 JS 模块", "JS module"), ("运行时字段", "Runtime fields"), ("响应 Schema", "Response schema"),
    ]:
        value = value.replace(zh, en)
    if re.search(r'[\u4e00-\u9fff]', value):
        raise ValueError(f"missing English version label for {value}")
    return value


def assemble(entries, guide, mirror):
    locales = guide["interfaces"]
    keys = [entry["id"] for entry in entries]
    if len(set(keys)) != len(keys):
        raise ValueError("duplicate Bridge IDs")
    require_same(keys, locales, "tools/reference/bridge.json")
    preconditions = {row["id"]: row for row in mirror["interfaces"]}
    require_same(native_actions(), [key for key, item in locales.items()
                                    if item["access"] not in {"module", "runtime"}], "Store action list")
    require_same([entry["category"] for entry in entries], guide["categories"], "Bridge categories")
    require_same([app["id"] for entry in entries for app in entry["examples"]], guide["examples"], "example apps")
    by_id = {row["id"]: row for row in entries}
    result = []
    for key, translation in locales.items():
        row = by_id[key]
        if not re.fullmatch(r'[A-Za-z][\w-]*', key) or translation["access"] not in ACCESS:
            raise ValueError(f"{key}: invalid interface or access policy")
        if key not in preconditions or preconditions[key]["name"] != row["name"]:
            raise ValueError(f"{key}: SDK Lab preconditions are missing or stale")
        if not row["usage"] or not all(translation.get(field) for field in ("name", "summary", "returns")):
            raise ValueError(f"{key}: supply a usage example and complete English text")
        if translation["access"] not in {"module", "runtime"} and f"callNative('{key}'" not in row["usage"]:
            raise ValueError(f"{key}: native example is missing the matching action")
        for section in ("parameters", "output", "events"):
            names = [field["name"] for field in row[section]]
            labels = translation.get(section, {})
            require_same(names, labels, f"{key}.{section} English descriptions")
            if len(names) != len(set(names)) or not all(labels.values()):
                raise ValueError(f"{key}.{section}: duplicate field or empty translation")
        for example in row["examples"]:
            path = f'/lab/examples/{example["id"]}/v1/index.html'
            if path != example["path"] or not (SITE / path[1:]).is_file():
                raise ValueError(f"{key}: missing SDK Lab example {path}")
        en = {k: v for k, v in translation.items() if k != "access"}
        en.update(category=guide["categories"][row["category"]], version=english(row["version"]),
                  hostSupport=english(row["hostSupport"]))
        result.append({"swift": row, "en": en, "access": translation["access"],
                       "preconditions": preconditions[key]["preconditions"]})
    return result


def generate(mirror, framework, switch_cases):
    digest = hashlib.sha256(b"\0".join(path.read_bytes() for path in SWIFT)).hexdigest()
    guide = json.loads(COPY.read_text())
    interfaces = assemble(swift_catalog(digest), guide, mirror)
    if framework:
        check_scopes(guide["interfaces"], framework, switch_cases)
    document = {"schemaVersion": 1, "swiftSHA256": digest, "examples": guide["examples"], "interfaces": interfaces}
    return json.dumps(document, ensure_ascii=False, indent=2, sort_keys=True) + "\n", interfaces


def render_actions(page, interfaces, *, markdown=False, chinese=False):
    indent = "" if markdown or chinese else " " * 16
    start = indent + "<!-- bridge-actions:start -->\n"
    end = indent + "<!-- bridge-actions:end -->"
    if page.count(start) != 1 or page.count(end) != 1 or page.index(start) >= page.index(end):
        raise ValueError("missing Bridge reference table markers")
    rows = ["| Action | Scope | Behaviour |\n| --- | --- | --- |\n"] if markdown else []
    for item in interfaces:
        swift, access = item["swift"], item["access"]
        key, summary = swift["id"], item["en"]["summary"]
        if chinese:
            label = {"capability": "宿主能力", "runtime": "运行时字段", "module": "独立模块", "query": "只读查询"}.get(access, access)
            rows.append(f'<tr><td><a href="/docs/bridge/?lang=zh#{key}"><code>{key}</code></a> '
                        f'{html.escape(swift["name"])}</td><td>{html.escape(swift["hostSupport"])}</td><td>{label}</td></tr>\n')
        elif access in SCOPES:
            if markdown:
                summary = summary.replace("|", r"\|").replace("\n", " ")
                rows.append(f"| `{key}` | `{access}` | {summary} |\n")
            else:
                rows.append(f"{indent}<tr><td><code>{key}</code></td>"
                            f"<td>{access}</td><td>{html.escape(summary)}</td></tr>\n")
    return page.split(start)[0] + start + "".join(rows) + end + page.split(end)[1]
