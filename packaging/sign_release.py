#!/usr/bin/env python3
"""Sign a release, so that the plugin installs it as an update.

    packaging/sign_release.py new-key <file>              once: the key for all releases
    packaging/sign_release.py folder <kind> <folder> <version>
    packaging/sign_release.py manifest <release folder> <version>

``make_release_zips.sh`` calls the last two when KINDLE_ANKI_RELEASE_KEY names
the key. The key stays outside the repository; the plugin has its public half in
``updatekey.lua``. Without the key no installed plugin can ever be updated
again, and whoever has it can install anything: keep it in two safe places.

Needs the ``openssl`` program.
"""

from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
PUBLIC_KEY = ROOT / "plugin" / "kindleanki.koplugin" / "updatekey.lua"
NOTES = ROOT / "packaging" / "update-notes.json"
PROGRAM = "kindle-anki-engine"
# GitHub mirrors that worked when this was last checked. The plugin takes the
# list from the newest release it has seen.
MIRRORS = ["https://gh-proxy.com/", "https://gh.ddlc.top/", "https://ghproxy.net/"]


def openssl(*args: str, text: bytes = b"") -> bytes:
    return subprocess.run(["openssl", *args], input=text, stdout=subprocess.PIPE, check=True).stdout


def modulus(key: str) -> str:
    return openssl("rsa", "-in", key, "-noout", "-modulus").decode().strip().split("=")[1].lower()


def new_key(path: Path, public_key: Path = PUBLIC_KEY) -> None:
    if path.exists():
        raise SystemExit(f"{path} exists already")
    if re.search(r'^return ""$', public_key.read_text("utf-8"), re.M) is None:
        raise SystemExit(f"{public_key} already has a key; installed plugins accept only that one")
    # Readable by its owner alone from the first byte on.
    handle = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(handle, "wb") as file:
        file.write(openssl("genrsa", "3072"))
    text = public_key.read_text("utf-8")
    public_key.write_text(text.replace('return ""', f'return "{modulus(str(path))}"'), "utf-8")


def signed(content: dict, key: str) -> str:
    text = json.dumps(content, ensure_ascii=False, sort_keys=True)
    signature = openssl("dgst", "-sha256", "-sign", key, text=text.encode("utf-8"))
    return json.dumps({"signed": text, "signature": signature.hex()}, ensure_ascii=False)


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def sign_folder(kind: str, folder: Path, version: str, key: str) -> None:
    """Put the hash of every file in the folder into its release.json."""

    if kind == "plugin":
        inside = re.search(r'version = "([^"]*)"', (folder / "_meta.lua").read_text("utf-8")).group(1)
        if inside != version:
            raise SystemExit(f"_meta.lua says version {inside}, not {version}")
    target = folder / "release.json"
    target.unlink(missing_ok=True)
    files = {path.relative_to(folder).as_posix(): sha256(path) for path in sorted(folder.rglob("*")) if path.is_file()}
    target.write_text(signed({"kind": kind, "version": version, "files": files}, key), "utf-8")


def manifest(folder: Path, version: str, key: str, engine_program: Path | None = None) -> None:
    """Write update.json for the zips of this version in the release folder."""

    notes = json.loads(NOTES.read_text("utf-8"))
    if notes["version"] != version:
        raise SystemExit(f"packaging/update-notes.json is about {notes['version']}, not {version}")

    def entry(name: str) -> dict:
        path = folder / name
        return {"name": name, "size": path.stat().st_size, "sha256": sha256(path)}

    content = {
        "kind": "update",
        "version": version,
        "notes": {"zh": notes["zh"], "en": notes["en"]},
        "mirrors": MIRRORS,
        "plugin": entry(f"kindleanki.koplugin-v{version}.zip"),
    }
    engine = f"kindle-anki-engine-v{version}.zip"
    if (folder / engine).exists():
        program = engine_program or ROOT / "dist" / "kindle-anki-engine-kindle"
        content["engine"] = {**entry(engine), "program": sha256(program)}
    (folder / "update.json").write_text(signed(content, key), "utf-8")


def release_key() -> str:
    key = os.environ.get("KINDLE_ANKI_RELEASE_KEY", "")
    if not key:
        raise SystemExit("KINDLE_ANKI_RELEASE_KEY does not name the release key")
    if modulus(key) not in PUBLIC_KEY.read_text("utf-8"):
        raise SystemExit(f"{PUBLIC_KEY} is not the public half of this key")
    return key


def main(args: list[str]) -> None:
    if len(args) == 2 and args[0] == "new-key":
        new_key(Path(args[1]))
    elif len(args) == 4 and args[0] == "folder" and args[1] in ("plugin", "engine"):
        sign_folder(args[1], Path(args[2]), args[3], release_key())
    elif len(args) == 3 and args[0] == "manifest":
        manifest(Path(args[1]), args[2], release_key())
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
