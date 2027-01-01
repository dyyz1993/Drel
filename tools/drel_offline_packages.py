"""Build the cumulative offline examples for a full Cloudflare Pages snapshot."""

from __future__ import annotations

import argparse
import hashlib
import json
import mimetypes
import shutil
import tempfile
import zipfile
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build"
RESOURCES = ROOT / "test_resources"
ORIGIN = "https://drel.app"
MIME = {".js": "text/javascript", ".svg": "image/svg+xml", ".html": "text/html", ".css": "text/css"}


@dataclass(frozen=True)
class Example:
    slug: str
    source: str
    icon: str
    app_id: str
    name: str
    short_name: str
    archive: str
    background: str = "#f7f7fb"
    version: str = "3"


# Publish all earlier examples too. A template-only Pages snapshot once removed
# both offline examples from production. Asset paths and package versions differ.
EXAMPLES = (
    Example("offline", "offline-package", "offline-demo", "dev.drel.offline-demo",
            "Drel Offline Demo", "Offline Demo", "drel-offline-demo-v1.zip"),
    Example("offline-network", "offline-network-demo", "offline-network", "dev.drel.offline-network-demo",
            "Drel 离线网络演示", "离线网络", "drel-offline-network-demo-v1.zip", "#f6f7fb"),
    Example("template", "data-template", "data-template", "dev.drel.data-template",
            "Drel Data Template", "Data Template", "drel-data-template-v1.zip"),
)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def write_manifest(path, data):
    # The signed digest binds the exact bytes, including key order and whitespace.
    encoded = json.dumps(data, ensure_ascii=False, separators=(",", ":"), sort_keys=True).encode()
    path.write_bytes(encoded)
    return sha(encoded)


def archive(target, name):
    # Stable order, permissions and time independent of the checkout and host.
    assets = target / "v1"
    paths = [assets, *sorted(assets.rglob("*")), target / "package.json", target / "manifest.webmanifest"]
    with zipfile.ZipFile(target / name, "w") as bundle:
        for path in paths:
            folder = path.is_dir()
            entry = zipfile.ZipInfo(path.relative_to(target).as_posix() + ("/" if folder else ""))
            entry.create_system = 3
            entry.external_attr = ((0o40755 << 16) | 0x10) if folder else (0o100644 << 16)
            bundle.writestr(entry, b"" if folder else path.read_bytes(), compress_type=zipfile.ZIP_DEFLATED)


def build_example(stage, example):
    path = f"/test/{example.slug}"
    base = ORIGIN + path
    target = stage / path[1:]
    source = RESOURCES / example.source / "v1"
    if source.is_symlink() or any(item.is_symlink() for item in source.rglob("*")):
        raise ValueError(f"offline resources cannot be symbolic links: {source}")
    if not (source / "index.html").is_file():
        raise ValueError(f"missing offline entrypoint: {source}")
    assets = target / "v1"
    shutil.copytree(source, assets)
    # Store icons outside v1 so they cannot change the signed resource digest.
    (target / "assets").mkdir(exist_ok=True)
    shutil.copyfile(RESOURCES / f"app-icons/{example.icon}.png", target / "assets/app-icon.png")
    files = []
    for item in sorted(assets.rglob("*")):
        if item.is_file():
            relative = item.relative_to(assets).as_posix()
            data = item.read_bytes()
            files.append({
                "path": relative, "url": f"{base}/v1/{relative}", "sha256": sha(data), "size": len(data),
                "mimeType": MIME.get(item.suffix) or mimetypes.guess_type(item.name)[0] or "application/octet-stream",
            })
    package_digest = write_manifest(target / "package.json", {
        "schemaVersion": "1", "appId": example.app_id, "version": example.version,
        "entrypoint": "index.html", "files": files,
    })
    offline = {
        "version": example.version, "resource_manifest": f"{base}/package.json",
        "resource_manifest_sha256": package_digest,
    }
    start = f"{base}/v1/index.html"
    web_digest = write_manifest(target / "manifest.webmanifest", {
        "id": base + "/", "name": example.name, "short_name": example.short_name,
        "start_url": start, "scope": base + "/", "display": "standalone",
        "theme_color": "#5b5cf0", "background_color": example.background,
        "icons": [{"src": f"{base}/assets/app-icon.png", "sizes": "512x512", "type": "image/png", "purpose": "any"}],
        "drel_offline": offline,
    })
    parent = {
        "schemaVersion": "1", "appId": example.app_id, "name": example.name, "startURL": start,
        "allowedOrigins": [ORIGIN], "capabilities": [], "routes": [f"{path}/v1/index.html"],
        "cache": {
            "strategy": "manifest", "version": example.version, "persistent": True,
            "resourceManifestURL": offline["resource_manifest"], "resourceManifestSHA256": package_digest,
            "restoresLastState": True,
        },
        "webManifest": {"url": f"{base}/manifest.webmanifest", "sha256": web_digest},
        "drel_offline": offline,
    }
    metadata = {"packageSHA256": package_digest, "webManifestSHA256": web_digest, "files": len(files)}
    (target / "gateway-manifest.json").write_text(json.dumps(parent, ensure_ascii=False, indent=2, sort_keys=True) + "\n")
    (target / "build-metadata.json").write_text(json.dumps(metadata, indent=2) + "\n")
    archive(target, example.archive)
    prefix = "network_" if example.slug == "offline-network" else ""
    print(f"{prefix}package_sha256={package_digest}\n{prefix}web_manifest_sha256={web_digest}\n{prefix}files={len(files)}")
    return dict(metadata, slug=example.slug, appId=example.app_id, version=example.version,
                archive=example.archive, size=sum(item["size"] for item in files))


def validate_stage(stage):
    stage = stage.absolute()
    if (BUILD not in stage.parents or ".." in stage.parts or stage.resolve() != stage
            or stage.is_symlink() or (stage.exists() and not stage.is_dir())):
        raise ValueError(f"expected a staging directory below {BUILD}, got {stage}")
    return stage


def build(stage, through):
    stage = validate_stage(stage)
    stage.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="drel-packages-", dir=stage.parent) as temporary:
        new = Path(temporary) / "site"
        old = Path(temporary) / "previous"
        shutil.copytree(ROOT / "docs/site", new)
        index = []
        for example in EXAMPLES:
            index.append(build_example(new, example))
            if example.slug == through:
                break
        write_manifest(new / "docs/offline/examples.json", {"schemaVersion": 1, "examples": index})
        # Keep a complete previous snapshot until the new one is ready.
        if stage.exists():
            stage.rename(old)
        try:
            new.rename(stage)
        except OSError:
            if old.exists():
                old.rename(stage)
            raise
    print(f"stage={stage}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("through", choices=[example.slug for example in EXAMPLES])
    parser.add_argument("stage", type=Path)
    args = parser.parse_args()
    try:
        build(args.stage, args.through)
    except (OSError, ValueError) as error:
        parser.error(str(error))
