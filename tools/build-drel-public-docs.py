"""Publish selected API contracts and localized public release notes."""
from html import escape
import json
from pathlib import Path
import re
import sys
from urllib.parse import urljoin

ROOT = Path(__file__).resolve().parents[1]


def build(stage):
    api = stage / "docs/api"
    api.mkdir(exist_ok=True)
    for name in ("push-v2.md", "drel-selfhosted-push.md"):
        text = (ROOT / "docs/api" / name).read_text(encoding="utf-8")
        # Keep sibling references usable outside the repository.
        base = "https://github.com/dyyz1993/Drel/blob/main/docs/api/"
        text = re.sub(r'\]\((?!#)([^)\s]+)\)', lambda m: "](" + urljoin(base, m[1]) + ")", text)
        (api / name).write_text(text, encoding="utf-8")

    log = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
    # Some historical versions have duplicate headings or a previous build's store copy.
    legacy = json.loads(Path(__file__).with_name("drel-legacy-notes.json").read_text(encoding="utf-8"))
    releases = {}
    for version, date in re.findall(r"^## \[(\d+\.\d+\.\d+)\] — (\d{4}-\d\d-\d\d)", log, re.M):
        releases[version] = max(date, releases.get(version, ""))
    entries = []
    for version in sorted(releases, key=lambda v: tuple(map(int, v.split("."))), reverse=True):
        date = releases[version]
        path = ROOT / "docs/release" / version / "app-store-metadata.json"
        notes = json.loads(path.read_text(encoding="utf-8")) if path.exists() else {}
        en = notes.get("en-US", {}).get("whatsNew")
        zh = notes.get("zh-Hans", {}).get("whatsNew")
        if version in legacy:
            en, zh = legacy[version]
        if en and zh:
            body = f'<p data-zh="{escape(zh)}">{escape(en)}</p>'
        else:
            anchor = version.replace(".", "") + "--" + date
            body = (f'<a href="https://github.com/dyyz1993/Drel/blob/main/CHANGELOG.md#{anchor}" '
                    'data-zh="查看技术日志 ↗">View engineering notes ↗</a>')
        entries.append(f'<section><h2>v{version}<time>{date}</time></h2><div>{body}</div></section>')
    page = stage / "changelog/index.html"
    template = (ROOT / "docs/site/changelog/index.html").read_text(encoding="utf-8")
    if not entries or "<!-- releases -->" not in template:
        raise ValueError("Missing release headings or changelog placeholder")
    page.write_text(template.replace("<!-- releases -->", "\n    ".join(entries)), encoding="utf-8")


if __name__ == "__main__":
    build(Path(sys.argv[1]))
