#!/usr/bin/env python3
"""Put the website and the released files into dist/site/, ready to upload.

    python3 scripts/assemble-site.py 0.3.1           the files of make_release_zips.sh 0.3.1
    python3 scripts/assemble-site.py --check <url>   what is online against dist/site/

The files go to download/, where people and installed plugins fetch them. The page
gets their names, versions and sizes and shows buttons for them. Nothing is uploaded.
"""

from __future__ import annotations

import hashlib
import json
import re
import shutil
import sys
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MAX_BYTES = 25 * 1024 * 1024  # of one file on Cloudflare Pages
# What Cloudflare adds to the front page to count visits; nowhere else (site/_headers).
STATISTICS = re.compile(rb'<script [^>]*src="https://static\.cloudflareinsights\.com/beacon[^>]*></script>\n?')
EMPTY = '<script type="application/json" id="release-files">null</script>'


def released(release: Path, version: str) -> dict[str, tuple[str, str]]:
    """The files of this release: what the page calls them, their name and version."""

    def own_version(source: str, pattern: str) -> str:
        found = re.search(pattern, (ROOT / source).read_text("utf-8"))
        if not found:
            raise SystemExit(f"no version in {source}")
        return found.group(1)

    addon = own_version("anki-addon/kindle_anki_sync/manifest.json", r'"human_version": *"([^"]+)"')
    app = own_version("android/app/build.gradle", r"""versionName *[= ] *['"]([^'"]+)""")
    names = {
        "plugin": (f"kindleanki.koplugin-v{version}.zip", version),
        "addon": (f"kindle-anki-sync-v{addon}.ankiaddon", addon),
        "android": (f"Kindle-Anki-Android-v{app}.apk", app),
        "converter": (f"Kindle-Anki-converter-v{version}.html", version),
        "engine": (f"kindle-anki-engine-v{version}.zip", version),
    }
    for key in ("plugin", "addon", "converter"):
        if not (release / names[key][0]).is_file():
            raise SystemExit(f"{names[key][0]} is missing: run packaging/make_release_zips.sh {version}")
    return {key: name for key, name in names.items() if (release / name[0]).is_file()}


def assemble(version: str, release: Path, out: Path) -> None:
    files = released(release, version)
    shutil.rmtree(out, ignore_errors=True)
    shutil.copytree(ROOT / "site", out)
    download = out / "download"
    download.mkdir()
    for name, _ in files.values():
        shutil.copy2(release / name, download / name)

    # Kindles ask for this one. It names the zips it was signed with.
    update = release / "update.json"
    if update.is_file():
        text = update.read_text("utf-8")
        for name in (files["plugin"][0], files.get("engine", ("",))[0]):
            if name not in text or (name and hashlib.sha256((release / name).read_bytes()).hexdigest() not in text):
                raise SystemExit(f"update.json is not about this {name}: run packaging/make_release_zips.sh again")
        shutil.copy2(update, download / "update.json")

    page = out / "index.html"
    html = page.read_text("utf-8")
    if EMPTY not in html:
        raise SystemExit("site/index.html has no place for the released files")
    listed = {
        key: {"name": name, "version": of, "size": (download / name).stat().st_size}
        for key, (name, of) in files.items()
    }
    html = html.replace(EMPTY, EMPTY.replace("null", json.dumps(listed)))
    # A browser that was here before must not mix the old files with the new page.
    for name in ("styles.css", "main.js"):
        mark = hashlib.sha256((out / name).read_bytes()).hexdigest()[:8]
        html = html.replace(f'"{name}"', f'"{name}?v={mark}"')
    page.write_text(html, "utf-8")

    for path in out.rglob("*"):
        if path.is_file() and path.stat().st_size > MAX_BYTES:
            raise SystemExit(f"{path.name} is larger than Cloudflare Pages takes (25 MiB)")
    print(f"{out}: " + ", ".join(sorted(path.name for path in download.iterdir())))
    if not update.is_file():
        print("No update.json, the release is not signed: Kindles will find no update here.", file=sys.stderr)


class Moved(urllib.request.HTTPRedirectHandler):
    """Pages sends name.html on to name with 308, which Python knows since 3.11."""

    def http_error_308(self, req, fp, code, msg, headers):
        return self.http_error_301(req, fp, 301, msg, headers)


def check(url: str, out: Path) -> None:
    opener = urllib.request.build_opener(Moved)

    def get(path: str) -> bytes:
        # As a browser asks: only then Cloudflare may add a script of its own to a page.
        request = urllib.request.Request(
            url.rstrip("/") + "/" + path,
            headers={"User-Agent": "Mozilla/5.0 (X11; Linux x86_64) Chrome/142.0.0.0", "Accept": "text/html,*/*"},
        )
        with opener.open(request, timeout=30) as answer:
            return answer.read()

    wrong = []
    for path in [out / "index.html", *sorted((out / "download").iterdir())]:
        name = "" if path.name == "index.html" else f"download/{path.name}"
        try:
            online = get(name)
            same = (online if name else STATISTICS.sub(b"", online)) == path.read_bytes()
        except urllib.error.URLError as problem:
            same = False
            print(problem, file=sys.stderr)
        print("ok  " if same else "BAD ", name or "/")
        if not same:
            wrong.append(name)
    # Pages answers a missing file with the front page unless there is a 404.html.
    try:
        get("download/no-such-file.zip")
        wrong.append("404")
        print("BAD  a missing file is not answered with 404")
    except urllib.error.HTTPError as problem:
        print("ok   a missing file" if problem.code == 404 else f"BAD  a missing file: {problem.code}")
        if problem.code != 404:
            wrong.append("404")
    if wrong:
        raise SystemExit(1)


def main(args: list[str]) -> None:
    if len(args) == 2 and args[0] == "--check":
        check(args[1], ROOT / "dist" / "site")
    elif len(args) == 1 and re.fullmatch(r"\d+(\.\d+)+", args[0]):
        assemble(args[0], ROOT / "dist" / "release", ROOT / "dist" / "site")
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
