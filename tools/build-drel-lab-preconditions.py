#!/usr/bin/env python3
"""Keep the SDK Lab's preconditions declared once and published everywhere.

The Swift table in ``SDKLabCatalog+Preconditions.swift`` is the only place a
precondition is written down. This tool reads that table and:

1. checks it — every catalogue entry has a row (an empty list counts), the
   copy is present and short, and with ``--framework`` every action the
   WebBridgeKit permission adapter prompts for declares that permission;
2. writes the JSON mirror ``docs/site/lab/v1/preconditions.json``;
3. renders the yellow「使用前须知」block into the docs pages and the skill
   between ``lab-preconditions:start`` / ``lab-preconditions:end`` markers;
4. confirms the lab page still carries the renderer the host relies on;
5. compiles the Swift catalog and publishes the bilingual Bridge reference,
   checking the Store actions and, with --framework, the declaration scopes.

Usage:
    python3 tools/build-drel-lab-preconditions.py            # write outputs
    python3 tools/build-drel-lab-preconditions.py --check    # fail if stale
    python3 tools/build-drel-lab-preconditions.py --check --framework ../WebBridgeKit-Framework

``--framework`` derives the action → iOS permission mapping from the pinned
framework source instead of trusting this table. The path must exist when it
is passed; the check never degrades to a silent skip.
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

import drel_reference as reference

ROOT = Path(__file__).resolve().parents[1]
LAB = ROOT / "SuperApp/Sources/Views/SDKLab"
TABLE = LAB / "SDKLabCatalog+Preconditions.swift"
CATALOGS = [LAB / "SDKLabCatalog.swift", LAB / "SDKLabCatalog+Media.swift"]
MIRROR = ROOT / "docs/site/lab/v1/preconditions.json"
LAB_PAGE = ROOT / "docs/site/lab/v1/index.html"
ZH_DOC = ROOT / "docs/site/docs/zh/index.html"
EN_DOCS = [
    ROOT / "docs/site/docs/bridge/index.html",
    ROOT / "docs/site/skills/drel-app-development/index.html",
]
SKILL = ROOT / "skills/drel-app-development/SKILL.md"
SITE_CSS = ROOT / "docs/site/assets/site.css"

START = "lab-preconditions:start"
END = "lab-preconditions:end"
BLOCK_RE = re.compile(
    r"(?P<head>^[ \t]*<!--[ \t]*" + re.escape(START) + r"[^\n]*-->\n)"
    r"(?P<body>.*?)"
    r"(?P<tail>^[ \t]*<!--[ \t]*" + re.escape(END) + r"[ \t]*-->)",
    re.MULTILINE | re.DOTALL,
)

SCHEMA_VERSION = 1

# Row factories: name → (kind, number of string arguments before the title).
FACTORIES = {
    "systemPermission": ("systemPermission", 1),
    "realDevice": ("realDevice", 0),
    "network": ("network", 0),
    "registeredApp": ("registeredApp", 0),
    "notificationsEnabled": ("notificationsEnabled", 0),
    "userGesture": ("userGesture", 0),
    "hostBuild": ("hostBuild", 1),
    "other": ("other", 0),
}

# English rendering for the docs and skill pages, which are in English. The
# Chinese copy stays the single authored text; an `other` title without a
# gloss fails the build instead of leaking Chinese into an English page.
KIND_SUMMARY = {
    "systemPermission": "iOS permission: {value}",
    "realDevice": "Physical device (not the simulator)",
    "network": "Network",
    "registeredApp": "Registered app on the device",
    "notificationsEnabled": "Notifications allowed",
    "userGesture": "User tap",
    "hostBuild": "Drel ≥ {value}",
}
OTHER_SUMMARY = {
    "网页应用需先声明": "Declared in the signed manifest",
    "网页应用需先声明并授权": "Declared in the signed manifest + Drel consent",
    "网页应用需先声明能力": "Capability declared in the signed manifest",
    "本机已生成推送地址": "Push address created in Drel",
    "仅在前台采集": "Foreground only",
    "模拟器需先设定位置": "Simulator: set a location first",
    "只影响网页容器": "Affects the Drel web container only",
    "相册里要有视频": "A video in the photo library",
    "URL 必须是一次性授权地址": "One-time grant URL only",
    "需要一条真实的审批请求": "An existing approval request",
    "只能响应等待中的审批": "Approval still pending",
    "体验室里的演示路径": "Demo path inside the SDK Lab",
}

PERMISSIONS = {"microphone", "location", "bluetooth", "camera"}
# A permission a row may name although the framework's adapter never asks
# iOS for it, with the reason it is still a real prompt. Empty today.
HOST_LEVEL_PROMPTS: dict[str, set[str]] = {}
BUILD_RE = re.compile(r"^\d+\.\d+(?:\.\d+)?(?: \(\d+\))?$")
TITLE_LIMITS = (2, 24)
DETAIL_LIMITS = (6, 160)

class GateError(Exception):
    """One reason the build cannot continue."""


def rel(path: Path) -> str:
    try:
        return path.relative_to(ROOT).as_posix()
    except ValueError:
        return str(path)


# ---------------------------------------------------------------------------
# Swift table
# ---------------------------------------------------------------------------


def lex(text: str) -> list[tuple[str, str]]:
    """Tokens of the marked Swift region: strings, identifiers, punctuation.

    Comments are dropped here, with string awareness, so a `//` inside a URL
    literal survives and a quoted example inside a comment is never parsed.
    """
    tokens: list[tuple[str, str]] = []
    index, size = 0, len(text)
    while index < size:
        char = text[index]
        if char.isspace():
            index += 1
        elif text.startswith("//", index):
            newline = text.find("\n", index)
            index = size if newline < 0 else newline
        elif text.startswith("/*", index):
            close = text.find("*/", index + 2)
            if close < 0:
                raise GateError(f"{rel(TABLE)}: unterminated block comment")
            index = close + 2
        elif char == '"':
            index += 1
            buffer: list[str] = []
            while index < size and text[index] != '"':
                current = text[index]
                if current == "\\":
                    if index + 1 >= size:
                        raise GateError(f"{rel(TABLE)}: dangling escape in a string")
                    following = text[index + 1]
                    if following == "(":
                        raise GateError(
                            f"{rel(TABLE)}: string interpolation is not supported in the table"
                        )
                    buffer.append({"n": "\n", "t": "\t"}.get(following, following))
                    index += 2
                else:
                    buffer.append(current)
                    index += 1
            if index >= size:
                raise GateError(f"{rel(TABLE)}: unterminated string")
            index += 1
            tokens.append(("str", "".join(buffer)))
        elif char.isalnum() or char == "_":
            end = index
            while end < size and (text[end].isalnum() or text[end] == "_"):
                end += 1
            tokens.append(("ident", text[index:end]))
            index = end
        else:
            tokens.append(("punct", char))
            index += 1
    return tokens


class TableParser:
    """Reads the `static let` rows and the table from the marked region."""

    def __init__(self, tokens: list[tuple[str, str]]):
        self.tokens = tokens
        self.position = 0
        self.constants: dict[str, object] = {}

    def peek(self) -> tuple[str, str]:
        if self.position >= len(self.tokens):
            return ("eof", "")
        return self.tokens[self.position]

    def take(self, kind: str, value: str | None = None) -> tuple[str, str]:
        token = self.peek()
        if token[0] != kind or (value is not None and token[1] != value):
            raise GateError(
                f"{rel(TABLE)}: expected {' '.join(filter(None, (kind, value)))}, "
                f"got {token[0]} {token[1]!r} (token {self.position})"
            )
        self.position += 1
        return token

    def parse(self) -> dict[str, list[dict]]:
        table: dict[str, list[dict]] | None = None
        while self.peek()[0] != "eof":
            self.take("ident", "static")
            self.take("ident", "let")
            name = self.take("ident")[1]
            self.skip_type_annotation()
            self.take("punct", "=")
            value = self.parse_value()
            if self.peek() == ("punct", ","):
                self.take("punct", ",")
            if name == "table":
                if not isinstance(value, dict):
                    raise GateError(f"{rel(TABLE)}: `table` must be a dictionary")
                table = value
            else:
                self.constants[name] = value
        if table is None:
            raise GateError(f"{rel(TABLE)}: no `static let table` between the markers")
        return table

    def skip_type_annotation(self) -> None:
        """Skip `: Type` up to the `=` that starts the value."""
        if self.peek() != ("punct", ":"):
            return
        depth = 0
        while True:
            token = self.peek()
            if token[0] == "eof":
                raise GateError(f"{rel(TABLE)}: type annotation without a value")
            self.position += 1
            if token == ("punct", "["):
                depth += 1
            elif token == ("punct", "]"):
                depth -= 1
            elif token == ("punct", "=") and depth == 0:
                self.position -= 1
                return

    def parse_value(self) -> object:
        """`[...]` (a list or an interface dictionary), a row, or a name."""
        if self.peek() != ("punct", "["):
            return self.parse_row_or_reference()
        self.take("punct", "[")
        if self.peek()[0] == "str":
            return self.parse_dictionary()
        rows: list[dict] = []
        while self.peek() != ("punct", "]"):
            row = self.parse_row_or_reference()
            if not isinstance(row, dict):
                raise GateError(f"{rel(TABLE)}: a list holds rows, not another list")
            rows.append(row)
            if self.peek() == ("punct", ","):
                self.take("punct", ",")
        self.take("punct", "]")
        return rows

    def parse_dictionary(self) -> dict[str, list[dict]]:
        table: dict[str, list[dict]] = {}
        while self.peek() != ("punct", "]"):
            interface = self.take("str")[1]
            self.take("punct", ":")
            value = self.parse_value()
            rows = value if isinstance(value, list) else [value]
            if interface in table:
                raise GateError(f"{rel(TABLE)}: `{interface}` is listed twice")
            table[interface] = rows
            if self.peek() == ("punct", ","):
                self.take("punct", ",")
        self.take("punct", "]")
        return table

    def parse_row_or_reference(self) -> object:
        """`.factory("…")`, `Type.factory("…")`, `.name` or a bare `name`."""
        if self.peek() == ("punct", "."):
            self.take("punct", ".")
        name = self.take("ident")[1]
        if self.peek() == ("punct", "."):
            self.take("punct", ".")
            name = self.take("ident")[1]
        if self.peek() != ("punct", "("):
            if name not in self.constants:
                raise GateError(f"{rel(TABLE)}: `{name}` is not defined in the marked region")
            return self.constants[name]
        self.take("punct", "(")
        arguments: list[str] = []
        while self.peek() != ("punct", ")"):
            arguments.append(self.take("str")[1])
            if self.peek() == ("punct", ","):
                self.take("punct", ",")
        self.take("punct", ")")
        if name not in FACTORIES:
            raise GateError(f"{rel(TABLE)}: `.{name}` is not a precondition factory")
        kind, leading = FACTORIES[name]
        # hostBuild derives its title from the build, so it takes one string less.
        expected = leading + (1 if kind == "hostBuild" else 2)
        if len(arguments) != expected:
            raise GateError(
                f"{rel(TABLE)}: `.{name}` takes {expected} strings, got {len(arguments)}"
            )
        value = arguments[0] if leading else None
        title = f"需要 Drel {value} 及以上" if kind == "hostBuild" else arguments[leading]
        return {"kind": kind, "value": value, "title": title, "detail": arguments[-1]}


def read_table() -> dict[str, list[dict]]:
    source = TABLE.read_text(encoding="utf-8")
    start_marker, end_marker = f"// {START}", f"// {END}"
    if source.count(start_marker) != 1 or source.count(end_marker) != 1:
        raise GateError(
            f"{rel(TABLE)}: needs exactly one `{start_marker}` and one `{end_marker}`"
        )
    region = source[source.index(start_marker) : source.index(end_marker)]
    return TableParser(lex(region)).parse()


def read_catalogue() -> list[tuple[str, str, str]]:
    """(id, name, category label) in browsing order.

    `SDKLabCatalog.interfaces()` splices `mediaInterfaces` between the main
    file's last interaction entry and its first media entry, so the media file
    is read at the splice point rather than after the whole main file.
    """
    source = CATALOGS[0].read_text(encoding="utf-8")
    enum_body = source.split("enum SDKLabCategory", 1)[1].split("\n}", 1)[0]
    labels = dict(re.findall(r'case (\w+) = "([^"]+)"', enum_body))
    if not labels:
        raise GateError(f"{rel(CATALOGS[0])}: SDKLabCategory labels could not be read")
    if source.count("+ mediaInterfaces +") != 1:
        raise GateError(
            f"{rel(CATALOGS[0])}: the catalogue no longer splices `+ mediaInterfaces +` exactly once; "
            "read_catalogue() needs to follow the new order"
        )
    before, after = source.split("+ mediaInterfaces +", 1)
    entries: list[tuple[str, str, str]] = []
    pattern = re.compile(
        r'interface\(\.init\(\s*id:\s*"([^"]+)"\s*,\s*kind:\s*\.\w+\s*,'
        r'\s*category:\s*\.(\w+)\s*,\s*name:\s*"([^"]*)"',
        re.DOTALL,
    )
    for origin, text in ((CATALOGS[0], before), (CATALOGS[1], CATALOGS[1].read_text(encoding="utf-8")), (CATALOGS[0], after)):
        for interface, category, name in pattern.findall(text):
            if category not in labels:
                raise GateError(f"{rel(origin)}: category `.{category}` has no label")
            entries.append((interface, name, labels[category]))
    if not entries:
        raise GateError("no catalogue entries found; the catalogue source moved")
    return entries


def summary(row: dict) -> str:
    """The English line the English pages show for a row."""
    if row["kind"] == "other":
        gloss = OTHER_SUMMARY.get(row["title"])
        if gloss is None:
            raise GateError(
                f"no English summary for the `other` row {row['title']!r}; add it to OTHER_SUMMARY"
            )
        return gloss
    value = row["value"] or ""
    if row["kind"] == "systemPermission":
        value = value[:1].upper() + value[1:]
    return KIND_SUMMARY[row["kind"]].format(value=value)


def check_copy(interface: str, rows: list[dict]) -> None:
    seen: set[tuple[str, ...]] = set()
    for row in rows:
        where = f"{interface}.{row['kind']}"
        title, detail = row["title"], row["detail"]
        if not TITLE_LIMITS[0] <= len(title) <= TITLE_LIMITS[1]:
            raise GateError(
                f"{where}: title must be {TITLE_LIMITS[0]}–{TITLE_LIMITS[1]} characters, got {len(title)}"
            )
        if not DETAIL_LIMITS[0] <= len(detail) <= DETAIL_LIMITS[1]:
            raise GateError(
                f"{where}: detail must be {DETAIL_LIMITS[0]}–{DETAIL_LIMITS[1]} characters, got {len(detail)}"
            )
        for text in (title, detail):
            if text != text.strip() or "\n" in text:
                raise GateError(f"{where}: copy is padded or spans lines")
        # Several `other` rows are fine; the same kind (and permission or
        # build) twice is a duplicate.
        key = (row["kind"], row["value"]) if row["kind"] != "other" else ("other", title)
        if key in seen:
            raise GateError(f"{interface}: `{title}` is declared twice")
        seen.add(key)
        if row["kind"] == "systemPermission" and row["value"] not in PERMISSIONS:
            raise GateError(f"{where}: unknown permission {row['value']!r}")
        if row["kind"] == "hostBuild" and not BUILD_RE.match(row["value"] or ""):
            raise GateError(
                f"{where}: build must look like 1.5.8 or 1.5.8 (172), got {row['value']!r}"
            )
        summary(row)


# ---------------------------------------------------------------------------
# Framework: what iOS really prompts for
# ---------------------------------------------------------------------------


def switch_cases(path: Path, signature: str) -> list[tuple[str, str]]:
    """(label, body) of every `case` in the function with `signature`."""
    text = path.read_text(encoding="utf-8")
    if signature not in text:
        raise GateError(f"{path.name}: `{signature}` was not found")
    body = text.split(signature, 1)[1]
    body = body[body.index("{") + 1 :]
    depth = 1
    for offset, char in enumerate(body):
        depth += char == "{"
        depth -= char == "}"
        if depth == 0:
            body = body[:offset]
            break
    cases = re.split(r"\n\s{8}case ", body)[1:]
    if not cases:
        raise GateError(f"{path.name}: no `case` clauses under `{signature}`")
    return [(case.partition(":")[0], case.partition(":")[2]) for case in cases]


def framework_required_permissions(framework: Path) -> dict[str, set[str]]:
    """Action → iOS permissions the pinned framework asks the user for.

    Two source facts are combined: `HTMLAppBridgeCapabilityPolicy` maps an
    action to its capabilities, and `HTMLAppSystemPermissionAdapter` says
    which of them reach iOS (the rest answer `.granted` without a prompt).
    """
    policy = framework / "Sources/Runtime/HTMLAppBridgeCapabilityPolicy.swift"
    adapter = framework / "Sources/Runtime/HTMLAppSystemPermissionAdapter.swift"
    models = framework / "Sources/Models/HTMLAppRuntimeModels.swift"
    for path in (policy, adapter, models):
        if not path.is_file():
            raise GateError(f"framework source missing: {path}")

    models_text = models.read_text(encoding="utf-8")
    enum_body = models_text.split("public enum HTMLAppCapability", 1)[1].split("\n}", 1)[0]
    capabilities = set(re.findall(r"^\s*case (\w+)\s*$", enum_body, flags=re.MULTILINE))
    if not capabilities:
        raise GateError("HTMLAppCapability cases could not be read")

    action_capabilities: dict[str, set[str]] = {}
    for label, rest in switch_cases(
        policy,
        "public static func capability(for action: String, body: [String: Any]) -> HTMLAppCapability?",
    ):
        found = {name for name in re.findall(r"\.([A-Za-z]\w+)", rest) if name in capabilities}
        for action in re.findall(r'"([^"]+)"', label):
            action_capabilities.setdefault(action, set()).update(found)

    prompting: set[str] = set()
    for label, rest in switch_cases(
        adapter,
        "public func authorizationStatus(for capability: HTMLAppCapability) -> HTMLAppCapabilityResult.Status",
    ):
        # A capability passes through when the only thing its status check
        # returns is `.granted`; anything else (an AVFoundation, CoreLocation,
        # CoreBluetooth or notification status) means iOS was asked.
        statements = re.sub(r"//[^\n]*", "", rest)
        returns = re.findall(r"\breturn\s+(\S+)", statements)
        if returns == [".granted"]:
            continue
        names = re.findall(r"\.([A-Za-z]\w+)", label)
        prompting.update(name for name in names if name in capabilities)
    if not {"microphone", "location"} <= prompting:
        raise GateError(
            "the adapter no longer reads as if microphone and location prompt; "
            "the parser needs updating before its verdict can be trusted"
        )

    return {
        action: {name for name in names if name in prompting}
        for action, names in action_capabilities.items()
    }


def check_against_framework(table: dict[str, list[dict]], framework: Path) -> list[str]:
    required = framework_required_permissions(framework)
    notes: list[str] = []
    for interface, rows in table.items():
        expected = required.get(interface)
        if expected is None:
            continue
        declared = {row["value"] for row in rows if row["kind"] == "systemPermission"}
        missing = expected - declared
        if missing:
            raise GateError(
                f"{interface}: the framework asks iOS for {sorted(missing)}, "
                "so the table must declare that systemPermission"
            )
        invented = declared - expected - HOST_LEVEL_PROMPTS.get(interface, set())
        if invented:
            raise GateError(
                f"{interface}: the framework never asks iOS for {sorted(invented)}; "
                "drop the row or list it in HOST_LEVEL_PROMPTS with the reason"
            )
        notes.append(f"{interface}: {sorted(expected) or 'no iOS prompt'} ✓")
    return notes


# ---------------------------------------------------------------------------
# Outputs
# ---------------------------------------------------------------------------


def mirror_document(catalogue: list[tuple[str, str, str]], table: dict[str, list[dict]]) -> dict:
    interfaces = []
    for interface, name, category in catalogue:
        rows = []
        for row in table[interface]:
            rows.append(
                {
                    "kind": row["kind"],
                    "value": row["value"],
                    "title": row["title"],
                    "detail": row["detail"],
                    "summary": summary(row),
                }
            )
        interfaces.append(
            {"id": interface, "name": name, "category": category, "preconditions": rows}
        )
    return {"schemaVersion": SCHEMA_VERSION, "source": rel(TABLE), "interfaces": interfaces}


def dumps(document: dict) -> str:
    return json.dumps(document, ensure_ascii=False, indent=2) + "\n"


def escape(text: str) -> str:
    return (
        text.replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
        .replace('"', "&quot;")
    )


# The Lucide `triangle-alert` outline, defined once per callout and reused by
# every row, so the notice needs no image asset.
ICON_DEF = (
    '<svg width="0" height="0" style="position:absolute" aria-hidden="true" focusable="false">'
    '<symbol id="lab-preconditions-alert" viewBox="0 0 24 24" fill="none" stroke="currentColor" '
    'stroke-width="2" stroke-linecap="round" stroke-linejoin="round">'
    '<path d="m21.73 18-8-14a2 2 0 0 0-3.48 0l-8 14A2 2 0 0 0 4 21h16a2 2 0 0 0 1.73-3Z"/>'
    '<path d="M12 9v4"/><path d="M12 17h.01"/></symbol></svg>'
)
ICON = (
    '<svg class="lab-preconditions-icon" aria-hidden="true" focusable="false">'
    '<use href="#lab-preconditions-alert"></use></svg>'
)


def zh_block(mirror: dict) -> str:
    lines = [
        '<div class="docs-callout docs-callout-warning lab-preconditions" id="lab-preconditions" '
        'role="note" aria-label="使用前须知">',
        f"{ICON_DEF}{ICON}<strong>使用前须知</strong>",
        "<p>下面是每个接口调用前要满足的条件，和 App「SDK 体验室」里的黄色提示逐字相同：权限、真机、联网、"
        "已注册的应用、需要用户点击、最低 Drel 版本。标了「无前置条件」的接口可以直接调用。</p>",
        '<ul class="lab-preconditions-list">',
    ]
    for interface in mirror["interfaces"]:
        rows = interface["preconditions"]
        lines.append(f"<li><code>{escape(interface['id'])}</code> {escape(interface['name'])}")
        if not rows:
            lines.append(" — 无前置条件</li>")
            continue
        lines.append("<ul>")
        for row in rows:
            lines.append(
                f"<li>{ICON}<span><strong>{escape(row['title'])}</strong> "
                f"{escape(row['detail'])}</span></li>"
            )
        lines.append("</ul></li>")
    lines.append("</ul></div>")
    return "\n".join(lines) + "\n"


def en_block(mirror: dict) -> str:
    lines = [
        '<div class="docs-callout docs-callout-warning lab-preconditions" role="note" '
        'aria-label="Before you call">',
        f"{ICON_DEF}{ICON}<strong>Before you call</strong>",
        "<p>What has to be true first, for every SDK Lab interface. The wording matches the yellow "
        '「使用前须知」notice in the app; <a href="/docs/zh/#lab-preconditions">'
        "the Chinese developer guide explains each one</a>.</p>",
        '<div class="docs-table lab-preconditions-table"><table><thead><tr><th>Interface</th>'
        "<th>Preconditions</th></tr></thead><tbody>",
    ]
    for interface in mirror["interfaces"]:
        rows = interface["preconditions"]
        cell = " · ".join(escape(row["summary"]) for row in rows) or "None"
        lines.append(f"<tr><td><code>{escape(interface['id'])}</code></td><td>{cell}</td></tr>")
    lines.append("</tbody></table></div></div>")
    return "\n".join(lines) + "\n"


def skill_block(mirror: dict, declared: list[str]) -> str:
    by_id = {interface["id"]: interface for interface in mirror["interfaces"]}
    for interface in declared:
        if interface not in by_id:
            raise GateError(f"declared names `{interface}`, which is not in the catalogue")
    lines = [
        "> [!WARNING]",
        "> **Preconditions.** Each action below only runs when what the table lists is true "
        "first. A call that fails one of them is rejected before the handler runs.",
        ">",
        "> | Action | Preconditions |",
        "> | --- | --- |",
    ]
    for interface in declared:
        rows = by_id[interface]["preconditions"]
        cell = " · ".join(row["summary"] for row in rows) or "None"
        lines.append(f"> | `{interface}` | {cell} |")
    lines += [
        ">",
        "> The table covers the declared native actions this skill documents. The same list for "
        "all SDK Lab interfaces, with the full notes, is in `interfaces` at "
        "https://drel.app/skills.json and at https://drel.app/docs/zh/#lab-preconditions.",
    ]
    return "\n".join(lines) + "\n"


def split_block(path: Path) -> tuple[str, str, str]:
    """(head, body, tail) of the generated block a template carries."""
    text = path.read_text(encoding="utf-8")
    matches = list(BLOCK_RE.finditer(text))
    if len(matches) != 1:
        raise GateError(
            f"{rel(path)}: needs exactly one `{START}` / `{END}` marker pair, "
            f"found {len(matches)}"
        )
    match = matches[0]
    return match.group("head"), match.group("body"), match.group("tail")


def with_block(path: Path, body: str) -> str:
    head, _, tail = split_block(path)
    text = path.read_text(encoding="utf-8")
    match = BLOCK_RE.search(text)
    assert match is not None
    return text[: match.start()] + head + body + tail + text[match.end() :]


def check_lab_page() -> None:
    page = LAB_PAGE.read_text(encoding="utf-8")
    for needle in (
        "function renderPreconditions(",
        ".preconditions {",
        "renderPreconditions(context.preconditions)",
        "context.preconditionsSurface !== 'native'",
        "createElementNS('http://www.w3.org/2000/svg', 'svg')",
        "createElementNS('http://www.w3.org/2000/svg', 'path')",
    ):
        if needle not in page:
            raise GateError(f"{rel(LAB_PAGE)}: no longer contains {needle!r}")
    css = SITE_CSS.read_text(encoding="utf-8")
    if ".docs-callout-warning" not in css or ".lab-preconditions" not in css:
        raise GateError(f"{rel(SITE_CSS)}: the warning callout styles are missing")


def run(write: bool, framework: Path | None) -> int:
    catalogue = read_catalogue()
    table = read_table()
    ids = [interface for interface, _, _ in catalogue]
    if len(set(ids)) != len(ids):
        raise GateError("catalogue ids are not unique")
    missing = [interface for interface in ids if interface not in table]
    extra = sorted(set(table) - set(ids))
    if missing:
        raise GateError(
            "every interface needs a row in SDKLabPreconditions.table, even an empty `[]`; "
            "missing: " + ", ".join(missing)
        )
    if extra:
        raise GateError(
            "the table names interfaces that are not in the catalogue: " + ", ".join(extra)
        )
    for interface, rows in table.items():
        check_copy(interface, rows)
    if framework is not None:
        if not framework.is_dir():
            raise GateError(f"framework checkout not found at {framework}")
        for note in check_against_framework(table, framework):
            print(f"framework  {note}")

    mirror = mirror_document(catalogue, table)
    check_lab_page()

    catalog, interfaces = reference.generate(mirror, framework, switch_cases)
    declared = [row["swift"]["id"] for row in interfaces if row["access"] in reference.SCOPES]
    print(f"reference  {len(interfaces)} JS entries, {len(declared)} Manifest v2 actions")
    outputs = [
        (MIRROR, dumps(mirror)),
        (reference.CATALOG, catalog),
        (ZH_DOC, reference.render_actions(with_block(ZH_DOC, zh_block(mirror)), interfaces, chinese=True)),
        (EN_DOCS[0], reference.render_actions(with_block(EN_DOCS[0], en_block(mirror)), interfaces)),
        (EN_DOCS[1], with_block(EN_DOCS[1], en_block(mirror))),
        (SKILL, reference.render_actions(with_block(SKILL, skill_block(mirror, declared)), interfaces, markdown=True)),
    ]
    stale: list[str] = []
    for path, body in outputs:
        if path.exists() and path.read_text(encoding="utf-8") == body:
            continue
        stale.append(rel(path))
        if write:
            path.write_text(body, encoding="utf-8")

    if stale and not write:
        raise GateError(
            "stale generated files (run `python3 tools/build-drel-lab-preconditions.py`): "
            + ", ".join(stale)
        )

    declared = sum(1 for rows in table.values() if rows)
    print(
        f"{'wrote' if write else 'checked'} {len(table)} interfaces "
        f"({declared} with preconditions, {len(table) - declared} without); "
        f"{len(stale)} file(s) {'updated' if write else 'stale'}"
    )
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--write", action="store_true", help="write the outputs (default)")
    mode.add_argument("--check", action="store_true", help="fail when an output is stale")
    parser.add_argument(
        "--framework",
        type=Path,
        default=None,
        help="WebBridgeKit-Framework checkout to derive iOS permissions from",
    )
    args = parser.parse_args()
    try:
        return run(write=not args.check, framework=args.framework)
    except GateError as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
