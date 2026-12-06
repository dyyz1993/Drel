#!/usr/bin/env python3
"""Verify the release identity of a build before it ships.

The version identity of a Drel build is a triple:

    marketing version + build number + git commit

``project.yml`` is the single source of truth for the first two. This gate
asserts that:

1. every store-facing configuration has a unique marketing/build pair;
2. the marketing version that is being shipped has a changelog section;
3. that changelog section has a release directory with the required documents;
4. the release notes do not claim a feature the build does not contain
   (checked against the declared action allowlist);
5. a capability the shipped configuration allows is declared rather than
   hidden, including actions that are added behind `#if` flags or by the
   bluetooth helper the AppDelegate calls;
6. the working tree is clean enough to attribute the build to a commit.

The capability surface comes from the configuration the build is archived
from. A version that already has a ``v<marketing>+<build>`` tag is judged
against that tag's ``project.yml`` and ``AppDelegate.swift``; a build that is
not tagged yet is judged against the working tree.

Usage:
    python3 tools/verify-release-identity.py [--marketing 1.5.0] [--build 103]
        [--config Drel15Release]
"""

from __future__ import annotations

import argparse
import collections.abc
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROJECT_YML = ROOT / "project.yml"
CHANGELOG = ROOT / "CHANGELOG.md"
RELEASE_ROOT = ROOT / "docs" / "release"
APP_DELEGATE = ROOT / "SuperApp" / "Sources" / "AppDelegate.swift"
APP_DELEGATE_RELATIVE = "SuperApp/Sources/AppDelegate.swift"
# Files that add actions to the Store allowlist behind `#if` flags. The
# literal array lives in the AppDelegate; later trains add `insert(...)`
# lines next to the feature they enable, so the gate has to read both.
ALLOWLIST_SOURCES = (
    APP_DELEGATE_RELATIVE,
    "SuperApp/Sources/Views/ScreenshotAnnotation/ScreenshotAnnotationPresenter.swift",
)
# `bluetooth` is the one action no `insert` line next to the list adds: the
# managed-actions branch calls `DrelBluetoothAction.allowlistIfEnabled()` and
# the insert sits inside that helper, behind `DREL_183_BLUETOOTH`. It counts
# for a build only when that call really runs: see `helper_allowlist_actions`.
BLUETOOTH_ACTION_RELATIVE = "SuperApp/Sources/Configuration/DrelBluetoothAction.swift"

# Configurations that actually reach a store or a TestFlight group.
STORE_CONFIGS = ("Release", "Drel14Release", "Drel15Release", "Drel152Release", "Drel153Release")

# The publisher overrides MARKETING_VERSION / CURRENT_PROJECT_VERSION on the
# command line, so project.yml alone does not say which configuration a
# version was archived from. These are the ones that used their own
# configuration; every other 1.5.x release archived `Drel15Release`.
DEFAULT_CONFIG_FOR_VERSION = {
    "1.4.1": "Drel14Release",
    "1.5.2": "Drel152Release",
    "1.5.3": "Drel153Release",
}

# The actions the Drel 1.5 Store host policy allows. This is the fallback
# list, used only when the AppDelegate allowlist cannot be parsed. The
# authoritative source is the AppDelegate itself: see `store_allowlist()`.
#
# `clipboard` and `getLocation` are real, reviewable grant-based actions in
# the 1.5 build, so the copy has to describe them. The review notes must
# not claim less than the build actually does — an under-declared
# capability is the same Guideline 2.3.1 problem as an over-claimed one.
STORE_ACTION_ALLOWLIST = {
    "haptic",
    "vibrate",
    "share",
    "fullscreen",
    "clipboard",
    "getLocation",
    "addToHomeScreen",
    "sensors",
}

# Actions that read user data. They need a persistent, user-revocable
# grant, and they need their own review notes row.
GRANT_BASED_ACTIONS = {"clipboard", "getLocation", "sensors", "audioLevel"}

# Actions that only produce a transient, in-session effect. A manifest
# declaration is an allowlist for them, never standing user consent.
DECLARATION_ONLY_ACTIONS = {
    "haptic",
    "vibrate",
    "share",
    "fullscreen",
    "addToHomeScreen",
    "sensors",
}

# Capabilities the public copy must never claim. Each entry lists the
# English and the Chinese wording, because the release notes are bilingual
# and a copy check that only reads one language misses half the risk.
FORBIDDEN_CLAIMS = [
    ("camera scanning", "相机", "扫码"),
    ("photo library", "相册"),
    ("bluetooth", "蓝牙"),
    ("microphone", "麦克风"),
    ("javascript-to-native bridge", "原生 bridge", "原生桥"),
    ("contacts", "通讯录"),
]

# A forbidden claim becomes a required declaration once the shipped
# allowlist offers the matching action. The gate reads the allowlist from
# the build configuration, so opening a capability in a new release train
# needs no per-version exception here.
CLAIM_ACTIONS = {
    "camera scanning": {"pickImage"},
    "photo library": {"pickImage", "pickVideo"},
    "microphone": {"audioLevel"},
    "bluetooth": {"bluetooth"},
}

# Actions that read user media at the user's request through a system
# picker or the camera. They need their own review-notes row explaining how
# the user controls them.
USER_INITIATED_DATA_ACTIONS = {"pickImage", "pickVideo"}

CONTROL_MARKERS = (
    "grant",
    "permission",
    "revoke",
    "consent",
    "授权",
    "许可",
    "撤销",
    "同意",
)

BLOCK_RE = re.compile(
    r"^\s{2,}(?P<config>[A-Za-z0-9]+):\s*$"
    r"|^\s*MARKETING_VERSION:\s*\"(?P<marketing>[^\"]+)\""
    r"|^\s*CURRENT_PROJECT_VERSION:\s*\"(?P<build>[^\"]+)\"",
    re.M,
)


def parse_project_configs(text: str) -> dict[str, dict[str, str]]:
    """Return {config_name: {marketing, build}} for every configuration.

    A configuration block is a key at the ``configs:`` indentation level. Its
    marketing and build numbers may be declared inside the block or inherited
    from the target's base settings, so the base values are collected first and
    used as the fallback.
    """
    # Base (target level) values, inherited by configurations that omit them.
    base: dict[str, str] = {}
    base_marketing = re.search(r'^\s{8}MARKETING_VERSION:\s*"([^"]+)"', text, re.M)
    base_build = re.search(r'^\s{8}CURRENT_PROJECT_VERSION:\s*"([^"]+)"', text, re.M)
    if base_marketing:
        base["marketing"] = base_marketing.group(1)
    if base_build:
        base["build"] = base_build.group(1)

    configs: dict[str, dict[str, str]] = {}
    current: dict[str, str] | None = None
    in_configs = False
    config_indent = 0
    for line in text.splitlines():
        stripped = line.strip()
        if not in_configs:
            if re.match(r"^configs:\s*$", stripped):
                in_configs = True
                config_indent = len(line) - len(line.lstrip()) + 2
            continue
        indent = len(line) - len(line.lstrip())
        if indent < config_indent:
            # The block ended. A target-level block may be followed by another
            # target, so keep looking instead of stopping.
            in_configs = False
            current = None
            continue
        if indent == config_indent:
            config_match = re.match(r"^([A-Za-z0-9]+):\s*$", stripped)
            if config_match:
                current = configs.setdefault(config_match.group(1), dict(base))
            else:
                current = None
            continue
        if current is None:
            continue
        marketing = re.match(r'^MARKETING_VERSION:\s*"([^"]+)"', stripped)
        if marketing:
            current["marketing"] = marketing.group(1)
            continue
        build = re.match(r'^CURRENT_PROJECT_VERSION:\s*"([^"]+)"', stripped)
        if build:
            current["build"] = build.group(1)
    return configs


def run_git(args: list[str]) -> str:
    try:
        result = subprocess.run(
            ["git", *args], cwd=ROOT, capture_output=True, text=True, timeout=60
        )
        return result.stdout.strip()
    except (subprocess.SubprocessError, FileNotFoundError):
        return ""


def parse_config_conditions(text: str) -> dict[str, set[str]]:
    """Return {config_name: {flag, ...}} for every SWIFT_ACTIVE_COMPILATION_CONDITIONS.

    Walks the same ``configs:`` blocks as ``parse_project_configs``. A target
    may declare the conditions at its base level; configurations that omit
    them inherit that value.
    """
    base: set[str] = set()
    base_conditions = re.search(
        r'^\s{8}SWIFT_ACTIVE_COMPILATION_CONDITIONS:\s*(.+)$', text, re.M
    )
    if base_conditions:
        base = set(base_conditions.group(1).split())

    conditions: dict[str, set[str]] = {}
    current: set[str] | None = None
    in_configs = False
    config_indent = 0
    for line in text.splitlines():
        stripped = line.strip()
        if not in_configs:
            if re.match(r"^configs:\s*$", stripped):
                in_configs = True
                config_indent = len(line) - len(line.lstrip()) + 2
            continue
        indent = len(line) - len(line.lstrip())
        if indent < config_indent:
            in_configs = False
            current = None
            continue
        if indent == config_indent:
            config_match = re.match(r"^([A-Za-z0-9]+):\s*$", stripped)
            if config_match:
                current = conditions.setdefault(config_match.group(1), set(base))
            else:
                current = None
            continue
        if current is None:
            continue
        value = re.match(r"^SWIFT_ACTIVE_COMPILATION_CONDITIONS:\s*(.+)$", stripped)
        if value:
            current.clear()
            current.update(value.group(1).split())
    return conditions


def evaluate_condition(expression: str, enabled: set[str]) -> bool:
    """Evaluate a Swift ``#if`` expression made of flags, ``!``, ``&&`` and ``||``.

    Parenthesised sub-expressions are not supported; the AppDelegate only
    uses flat ``A && !B`` / ``A || B`` conditions.
    """

    def atom(token: str) -> bool:
        token = token.strip()
        if token.startswith("!"):
            return not atom(token[1:])
        return token in enabled

    return any(
        all(atom(token) for token in group.split("&&"))
        for group in expression.split("||")
    )


CONDITIONAL_ACTION_RE = re.compile(
    r'nativeActionAllowlist\?\.(?:insert\("(?P<one>[A-Za-z][A-Za-z0-9]*)"\)'
    r"|formUnion\(\[(?P<many>[^\]]*)\]\))"
)
DIRECTIVE_RE = re.compile(r"#(if|elseif|else|endif)\b(.*)")


def compiled_lines(text: str, enabled: set[str]) -> collections.abc.Iterator[tuple[int, str]]:
    """Yield ``(line number, code)`` for the lines that compile for ``enabled``.

    Walks the ``#if`` / ``#elseif`` / ``#else`` / ``#endif`` directives the
    way the compiler does for the flat flag expressions
    ``evaluate_condition`` understands. A comment is dropped first, so a
    directive inside one is not a directive.
    """
    # Each level is (a branch was already taken, this branch is active).
    stack: list[tuple[bool, bool]] = []
    for number, line in enumerate(text.splitlines(), start=1):
        code = line.split("//", 1)[0]
        directive = DIRECTIVE_RE.search(code)
        if directive:
            kind, expression = directive.group(1), directive.group(2).strip()
            if kind == "if":
                value = evaluate_condition(expression, enabled)
                stack.append((value, value))
            elif kind == "elseif" and stack:
                taken, _ = stack[-1]
                value = False if taken else evaluate_condition(expression, enabled)
                stack[-1] = (taken or value, value)
            elif kind == "else" and stack:
                taken, _ = stack[-1]
                stack[-1] = (True, not taken)
            elif kind == "endif" and stack:
                stack.pop()
            continue
        if all(active for _, active in stack):
            yield number, code


def conditional_allowlist_actions(text: str, enabled: set[str]) -> set[str]:
    """Return the actions added to the allowlist by lines compiled in for ``enabled``.

    Walks the ``#if`` / ``#elseif`` / ``#else`` / ``#endif`` directives and
    keeps only the ``insert("…")`` / ``formUnion([…])`` lines that the
    shipped configuration's compilation conditions actually compile.
    """
    actions: set[str] = set()
    for _, code in compiled_lines(text, enabled):
        for match in CONDITIONAL_ACTION_RE.finditer(code):
            if match.group("one"):
                actions.add(match.group("one"))
            for action in re.findall(r'"([A-Za-z][A-Za-z0-9]*)"', match.group("many") or ""):
                actions.add(action)
    return actions


def released_tree_sources(marketing: str | None, build: str | None) -> dict[str, str]:
    """Return project.yml and AppDelegate.swift as of the tag `v<marketing>+<build>`.

    A version that has already shipped is judged against the tree it shipped
    from, so a flag added to the same configuration later does not rewrite
    its verdict. Only the files the tag actually has are returned; the
    caller falls back to the working tree for the rest. A build that is not
    tagged yet (the usual case while publishing) returns an empty dict.
    """
    if not marketing or not build:
        return {}
    tag = f"v{marketing}+{build}"
    if not run_git(["rev-parse", "-q", "--verify", f"refs/tags/{tag}"]):
        return {}
    sources: dict[str, object] = {}
    project = run_git(["show", f"{tag}:project.yml"])
    if project:
        sources["project"] = project
    allowlist: list[str] = []
    for path in ALLOWLIST_SOURCES:
        content = run_git(["show", f"{tag}:{path}"])
        if content:
            allowlist.append(content)
    if allowlist:
        sources["allowlist"] = allowlist
    # A tag that predates the helper has none. The caller then judges that
    # build without it instead of borrowing the working tree's copy.
    helper = run_git(["show", f"{tag}:{BLUETOOTH_ACTION_RELATIVE}"])
    if helper:
        sources["helper"] = helper
    return sources


HELPER_CALL_RE = re.compile(r"\bDrelBluetoothAction\.allowlistIfEnabled\(\)")
ALLOWLIST_ASSIGNMENT_RE = re.compile(r"nativeActionAllowlist\s*=\s*\[")


def helper_allowlist_actions(
    helper_text: str, app_delegate_text: str, enabled: set[str]
) -> tuple[set[str], str]:
    """Return what ``DrelBluetoothAction.allowlistIfEnabled()`` adds, and why it adds nothing.

    The helper's ``insert("bluetooth")`` sits behind its own flag, so it
    compiles only for configurations that define it. It runs only where the
    AppDelegate calls it, and it survives only when that call comes after
    the branch has assigned the allowlist: an insert before the assignment
    is overwritten (1.5.9 build 174 shipped exactly that). All three have to
    hold before the action is part of the build's capability surface.

    The second value is ``""`` when the actions count or the flag is off.
    Otherwise it names the condition that failed: a flag that is on while
    the build does not offer the action is a defect of its own, not only a
    problem for the release copy.
    """
    added = conditional_allowlist_actions(helper_text, enabled)
    if not added:
        return set(), ""
    names = ", ".join(sorted(added))
    verb = "compiles" if len(added) == 1 else "compile"
    lead = f"{names} {verb} into DrelBluetoothAction for this configuration"
    assignment_line = None
    call_line = None
    for number, code in compiled_lines(app_delegate_text, enabled):
        if assignment_line is None and ALLOWLIST_ASSIGNMENT_RE.search(code):
            assignment_line = number
        if call_line is None and HELPER_CALL_RE.search(code):
            call_line = number
    if assignment_line is None:
        return set(), (
            f"{lead}, but the AppDelegate branch that ships never assigns the "
            f"allowlist, so the Store build does not offer {names}"
        )
    if call_line is None:
        return set(), (
            f"{lead}, but the AppDelegate branch that ships never calls "
            f"allowlistIfEnabled(), so the Store build does not offer {names}"
        )
    if call_line < assignment_line:
        return set(), (
            f"{lead}, but allowlistIfEnabled() is called at "
            f"AppDelegate.swift:{call_line}, before the allowlist assignment at line "
            f"{assignment_line}, so the insert is overwritten and the Store build "
            f"does not offer {names}"
        )
    return added, ""


def store_allowlist(
    conditions: set[str], texts: list[str] | None = None, helper_text: str | None = None
) -> tuple[set[str], str, str]:
    """Read the Drel 1.5 native action allowlist from the AppDelegate.

    The Store build's real capability surface is the
    `DREL_V2_MANAGED_ACTIONS_ONLY` branch of `AppDelegate.swift`: the
    literal array plus the actions that `insert` / `formUnion` add behind
    `#if` flags the shipped configuration enables, plus what the bluetooth
    helper adds when that branch really runs it. The release copy has to
    describe exactly this set: claiming more is a false claim, and claiming
    less hides a capability from review.

    `text` is the file content to read; it defaults to the working tree and
    may be the content at a release tag. `helper_text` is
    `DrelBluetoothAction.swift` as the judged tree has it: `None` reads the
    working tree, `""` means the tree has no such file (a release tag that
    predates it).

    Returns the action set, a human-readable source description, and the
    reason the bluetooth helper adds nothing although its flag is on (`""`
    when there is nothing to report).
    """
    if texts is None:
        texts = [
            path.read_text(encoding="utf-8")
            for path in (ROOT / p for p in ALLOWLIST_SOURCES)
            if path.is_file()
        ]
    if helper_text is None:
        helper_path = ROOT / BLUETOOTH_ACTION_RELATIVE
        helper_text = helper_path.read_text(encoding="utf-8") if helper_path.is_file() else ""
    if not texts:
        return set(STORE_ACTION_ALLOWLIST), "fallback (AppDelegate.swift missing)", ""
    match = re.search(
        r"#elseif DREL_V2_MANAGED_ACTIONS_ONLY.*?"
        r"nativeActionAllowlist\s*=\s*\[(.*?)\]",
        texts[0],
        re.S,
    )
    if not match:
        return set(STORE_ACTION_ALLOWLIST), "fallback (allowlist not found)", ""
    actions = set(re.findall(r'"([A-Za-z][A-Za-z0-9]*)"', match.group(1)))
    if not actions:
        return set(STORE_ACTION_ALLOWLIST), "fallback (allowlist empty)", ""
    for text in texts:
        actions |= conditional_allowlist_actions(text, conditions)
    source = ", ".join(ALLOWLIST_SOURCES)
    helper_actions, helper_problem = helper_allowlist_actions(helper_text, texts[0], conditions)
    if helper_actions:
        actions |= helper_actions
        source += f", {BLUETOOTH_ACTION_RELATIVE}"
    return actions, source, helper_problem


def mentioned_actions(text: str, allowlist: set[str]) -> set[str]:
    """Return the action names a release document actually discusses."""
    return {
        action
        for action in STORE_ACTION_ALLOWLIST | {"audioLevel", "getCapabilities"} | allowlist
        if action in text
    }


# A line that mentions a forbidden capability but denies offering it is fine.
NEGATION_MARKERS = (
    "not ",
    "no ",
    "never",
    "without",
    "unavailable",
    "are not",
    "is not",
    "does not",
    "cannot",
    "still not",
    "未",
    "不",
    "没有",
    "仍",
)

# Headings that frame the following text as a limitation rather than a
# capability list.
LIMITATION_HEADINGS = (
    "restrained capability scope",
    "not enabled",
    "not available",
    "what drel does not do",
    "remain unavailable",
    "remains unavailable",
    "不开放",
    "未开放",
    "能力范围保持克制",
)

# Phrases that assert a capability is present.
ASSERTION_MARKERS = (
    "now supports",
    "supports ",
    "includes ",
    "enables ",
    "added ",
    "adds ",
    "can now",
    "新",
    "支持",
    "新增",
)


def claims_capability(line: str, term: str) -> bool:
    """Return True when a line asserts that a capability is offered.

    A line that merely lists a capability as unavailable, or that denies it,
    is not a claim. Only an affirmative sentence about offering it is.
    """
    lowered = line.lower()
    if term.lower() not in lowered:
        return False

    # A limitation heading turns the whole bullet into a denial.
    for heading in LIMITATION_HEADINGS:
        if heading in lowered:
            return False

    # Look for a negation between the start of the sentence and the term.
    index = lowered.find(term.lower())
    prefix = lowered[max(0, index - 140) : index]
    if any(marker in prefix for marker in NEGATION_MARKERS):
        # A negation in the same clause usually wins, but an affirmative
        # marker in the same clause means the sentence is about offering it.
        if not any(marker in prefix for marker in ASSERTION_MARKERS):
            return False

    if any(marker in lowered for marker in ASSERTION_MARKERS):
        return True

    # No marker at all: a bare mention inside a capability list is a claim.
    return True


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--marketing")
    parser.add_argument("--build")
    parser.add_argument(
        "--config",
        help="configuration the build is archived from (default: the one "
        "recorded for --marketing, else Drel15Release)",
    )
    args = parser.parse_args()

    failures: list[str] = []

    if not PROJECT_YML.is_file():
        print("project.yml is missing.", file=sys.stderr)
        return 1

    released = released_tree_sources(args.marketing, args.build)
    project_text = released.get("project") or PROJECT_YML.read_text(encoding="utf-8")
    configs = parse_project_configs(project_text)
    conditions = parse_config_conditions(project_text)

    # The capability surface is judged against the configuration that is
    # actually archived: flags such as DREL_158_MEDIA_PICK decide which
    # actions the AppDelegate adds to the allowlist.
    shipped_config = args.config or DEFAULT_CONFIG_FOR_VERSION.get(args.marketing or "", "Drel15Release")
    if not args.config and shipped_config not in conditions:
        # The recorded configuration did not exist yet when this tree was
        # cut (a release tag predates it): judge the one that does.
        shipped_config = next(
            (name for name in ("Drel15Release", "Release") if name in conditions),
            shipped_config,
        )
    shipped_conditions: set[str] = set()
    if shipped_config in conditions:
        shipped_conditions = conditions[shipped_config]
    else:
        failures.append(
            f"[config] {shipped_config} has no SWIFT_ACTIVE_COMPILATION_CONDITIONS "
            f"in project.yml; pass --config to name the archived configuration."
        )
    released_allowlist = released.get("allowlist")
    allowlist, allowlist_source, helper_problem = store_allowlist(
        shipped_conditions,
        released_allowlist if released_allowlist is not None else None,
        released.get("helper", "") if released else None,
    )

    print("Store-facing configurations:")
    for name in STORE_CONFIGS:
        config = configs.get(name)
        if not config:
            if released:
                print(f"  {name:<16} (not in project.yml at this tag)")
            else:
                failures.append(f"[config] {name} configuration is missing from project.yml")
            continue
        marketing = config.get("marketing", "?")
        build = config.get("build", "?")
        print(f"  {name:<16} {marketing} ({build})")

    flags = " ".join(sorted(shipped_conditions)) or "(none)"
    if released:
        print(f"Judged against tag v{args.marketing}+{args.build} for project.yml and AppDelegate.swift")
    print(f"\nShipped configuration: {shipped_config} [{flags}]")
    print(f"Store action allowlist ({allowlist_source}): {', '.join(sorted(allowlist))}")
    # The helper's flag is on for this configuration, so the release is meant
    # to ship the action; a call that is missing or too early means it does not.
    if helper_problem:
        failures.append(f"[allowlist] {helper_problem}.")

    # A build number must be unique across configurations.
    build_numbers = {
        name: config.get("build")
        for name, config in configs.items()
        if config.get("build")
    }
    seen: dict[str, str] = {}
    for name, build in build_numbers.items():
        if build in seen:
            failures.append(
                f"[build] configurations {seen[build]} and {name} share build "
                f"number {build}. Build numbers must be unique per configuration."
            )
        else:
            seen[build] = name

    # The version being shipped must be documented.
    if args.marketing:
        marketing = args.marketing
        if marketing not in CHANGELOG.read_text(encoding="utf-8"):
            failures.append(
                f"[changelog] marketing version {marketing} has no CHANGELOG.md section."
            )
        release_dir = RELEASE_ROOT / marketing
        if not release_dir.is_dir():
            failures.append(
                f"[release] docs/release/{marketing}/ does not exist. A shipped "
                f"version needs its release notes and review notes."
            )
        else:
            for required in ("RELEASE-NOTES.md", "app-review-notes.md"):
                if not (release_dir / required).is_file():
                    failures.append(
                        f"[release] docs/release/{marketing}/{required} is missing."
                    )
            notes_path = release_dir / "RELEASE-NOTES.md"
            if notes_path.is_file():
                notes = notes_path.read_text(encoding="utf-8")
                # The public copy lives in a fenced block, one bullet per
                # capability. Judge each bullet as a whole: a negation may sit
                # on an earlier line of the same bullet.
                for bullet in re.findall(r"^[•\-*]\s*(.+?)(?=\n[•\-*]|\n```|\Z)",
                                         notes, re.M | re.S):
                    flattened = " ".join(bullet.split())
                    for entry in FORBIDDEN_CLAIMS:
                        label, *wording = entry
                        if CLAIM_ACTIONS.get(label, set()) & allowlist:
                            # The shipped build offers this capability, so the
                            # public copy may — and below must — describe it.
                            continue
                        for term in wording:
                            if not claims_capability(flattened, term):
                                continue
                            failures.append(
                                f"[claims] RELEASE-NOTES.md claims \"{label}\", "
                                f"which the Store host policy does not offer: "
                                f"{flattened[:80]}"
                            )
                            break

                # A capability the build offers has to be declared, not only
                # permitted: hiding it from the copy is the same 2.3.1
                # problem as over-claiming it.
                media_actions = {"pickImage", "pickVideo"} & allowlist
                if media_actions:
                    lowered_notes = notes.lower()
                    for language, declared in (
                        (
                            "zh-Hans",
                            any(term in notes for term in ("相册", "相机", "拍照")),
                        ),
                        (
                            "en-US",
                            any(
                                term in lowered_notes
                                for term in ("photo", "camera", "picture")
                            ),
                        ),
                    ):
                        if not declared:
                            failures.append(
                                f"[claims] RELEASE-NOTES.md ({language}) does not mention "
                                f"photo or camera picking, which the Store build allows "
                                f"({', '.join(sorted(media_actions))})."
                            )

            # The review notes must describe every action the Store build
            # actually allows. Under-declaring a capability is the same
            # Guideline 2.3.1 accuracy problem as over-claiming one: a
            # reviewer who finds an undisclosed action stops the review.
            review_path = release_dir / "app-review-notes.md"
            if review_path.is_file():
                review = review_path.read_text(encoding="utf-8")
                missing = sorted(allowlist - mentioned_actions(review, allowlist))
                if missing:
                    failures.append(
                        f"[review] app-review-notes.md does not describe "
                        f"{', '.join(missing)}, which the Store build allows "
                        f"(source: {allowlist_source}). Declare every allowed action so "
                        f"review sees the real capability surface."
                    )
                lowered = review.lower()
                for action in sorted(GRANT_BASED_ACTIONS & allowlist):
                    index = lowered.find(action.lower())
                    if index < 0:
                        continue
                    window = lowered[max(0, index - 200) :]
                    if not any(marker in window for marker in CONTROL_MARKERS):
                        failures.append(
                            f"[review] app-review-notes.md mentions {action} "
                            f"without explaining that it needs a persistent, "
                            f"user-revocable grant."
                        )
                # Media picking reads the user's photos at the user's
                # request. The review notes must say how the user stays in
                # control: the system picker, the iOS camera prompt and the
                # revocable grant.
                for action in sorted(USER_INITIATED_DATA_ACTIONS & allowlist):
                    index = lowered.find(action.lower())
                    if index < 0:
                        continue
                    window = lowered[index:]
                    if not any(marker in window[:400] for marker in CONTROL_MARKERS):
                        failures.append(
                            f"[review] app-review-notes.md mentions {action} "
                            f"without explaining how the user controls it "
                            f"(system picker, iOS permission prompt, revocable grant)."
                        )

    # The build must be attributable to a commit.
    commit = run_git(["rev-parse", "--short", "HEAD"])
    dirty = run_git(["status", "--porcelain"])
    print(f"\nCommit: {commit or '(not a git repository)'}")
    if commit and dirty:
        uncommitted = len([l for l in dirty.splitlines() if l.strip()])
        print(f"Working tree: {uncommitted} uncommitted change(s)")
        if args.marketing:
            failures.append(
                f"[git] the working tree has {uncommitted} uncommitted change(s). "
                f"Commit before shipping so the build maps to a known commit."
            )

    if args.build:
        print(f"Requested build: {args.build}")
        matching = [
            name
            for name, config in configs.items()
            if config.get("build") == args.build
        ]
        if not matching:
            print(f"  (not yet present in project.yml — expected for a new build)")

    if failures:
        print()
        for failure in failures:
            print(f"FAIL {failure}")
        print(f"\nSummary: 0 passed, {len(failures)} failed.")
        return 1

    print("\nSummary: all checks passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
