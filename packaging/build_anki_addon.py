#!/usr/bin/env python3
"""Build the Anki add-on: a .ankiaddon file to double-click with Anki installed.

    python3 packaging/build_anki_addon.py dist/release/kindle-anki-sync.ankiaddon
"""

from __future__ import annotations

from pathlib import Path
import sys
import zipfile

ROOT = Path(__file__).resolve().parent.parent
ADDON = ROOT / "anki-addon" / "kindle_anki_sync"
FILES = (
    "__init__.py", "engine.py", "wholedeck.py", "server.py", "service.py", "gui.py",
    "manifest.json", "config.json", "config.md",
)
# The converter's card rules, and lan_ip() for the address shown in Anki.
VENDOR = ("kindle_anki_importer.py", "kindle_apkg.py", "kindle_cards.py", "kindle_math.py", "kindle_pack_server.py", "kindle_zstd.py")


def build(target: Path) -> None:
    target.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as archive:
        for name in FILES:
            archive.write(ADDON / name, name)
        for name in VENDOR:
            archive.write(ROOT / "tools" / name, f"vendor/{name}")
        archive.write(ROOT / "plugin" / "kindleanki.koplugin" / "LICENSE", "LICENSE")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    build(Path(sys.argv[1]))
    print(sys.argv[1])
