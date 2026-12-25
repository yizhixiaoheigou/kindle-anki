#!/usr/bin/env python3
"""Put the website together: site/ with a release's files, ready to upload.

    packaging/build_site.py <release folder> <output folder>

The release folder is what make_release_zips.sh has filled. Its zips and its
signed update.json go to /download/, where installed plugins look for updates.
"""

from __future__ import annotations

import json
from pathlib import Path
import re
import shutil
import sys

ROOT = Path(__file__).resolve().parents[1]
# Cloudflare Pages takes no larger file.
MAX_BYTES = 25 * 1024 * 1024
FILES = {
    "plugin": "kindleanki.koplugin-v{version}.zip",
    "engine": "kindle-anki-engine-v{version}.zip",
    "converter": "Kindle-Anki-converter-v{version}.html",
    "addon": "kindle-anki-sync-v*.ankiaddon",
    "apk": "Kindle-Anki-Android-v*.apk",
}


def size_text(size: int) -> str:
    return f"{size / 1024 / 1024:.1f} MB" if size >= 1024 * 1024 else f"{max(1, round(size / 1024))} KB"


def fill(page: str, version: str, files: dict[str, Path]) -> str:
    page = re.sub(r"<!--if (\w+)-->(.*?)<!--end-->", lambda m: m.group(2) if m.group(1) in files else "", page, flags=re.S)
    page = page.replace("{{version}}", version)
    for key, path in files.items():
        page = page.replace("{{%s.href}}" % key, f"/download/{path.name}").replace("{{%s.size}}" % key, size_text(path.stat().st_size))
    if "{{" in page:
        raise SystemExit("a value is missing: " + page[page.index("{{"):][:40])
    return page


def build(release: Path, out: Path) -> None:
    update = release / "update.json"
    if not update.exists():
        raise SystemExit(f"{update} is missing: build the release with KINDLE_ANKI_RELEASE_KEY set")
    version = json.loads(json.loads(update.read_text("utf-8"))["signed"])["version"]
    files = {}
    for key, pattern in FILES.items():
        found = sorted(release.glob(pattern.format(version=version)))
        if len(found) > 1:
            raise SystemExit(f"more than one {key}: {', '.join(path.name for path in found)}")
        if found:
            files[key] = found[0]
    if "plugin" not in files:
        raise SystemExit(f"no plugin zip of version {version} in {release}")
    if out.exists():
        raise SystemExit(f"{out} exists already")
    shutil.copytree(ROOT / "site", out)
    for page in out.rglob("*.html"):
        page.write_text(fill(page.read_text("utf-8"), version, files), "utf-8")
    images = {name for page in out.rglob("*.html") for name in re.findall(r"/images/([\w-]+\.png)", page.read_text("utf-8"))}
    (out / "images").mkdir()
    for name in images:
        shutil.copy(ROOT / "screenshots" / name, out / "images" / name)
    shutil.copy(ROOT / "screenshots" / "dock-icon.png", out / "icon.png")
    (out / "download").mkdir()
    for path in [update, *files.values()]:
        if path.stat().st_size > MAX_BYTES:
            raise SystemExit(f"{path.name} is larger than 25 MB")
        shutil.copy(path, out / "download" / path.name)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    build(Path(sys.argv[1]), Path(sys.argv[2]))
