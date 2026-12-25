#!/usr/bin/env python3
"""How often our files were downloaded and updates looked for.

    python3 scripts/site-counts.py          a table; needs `wrangler` logged in (the owner's Mac)
    python3 scripts/site-counts.py --local  the same from a website tried on this computer

The website's own numbers come from Cloudflare (site/_worker.js), GitHub's from its
public list of releases. They count downloads, not people: somebody who installs
twice counts twice. Visits are in Cloudflare's dashboard, under Web Analytics.
"""

from __future__ import annotations

import json
import subprocess
import sys
import urllib.request
from datetime import datetime, timedelta, timezone
from pathlib import Path

WEBSITE = Path(__file__).resolve().parent.parent / "packaging" / "website"
RELEASES = "https://api.github.com/repos/yizhixiaoheigou/kindle-anki/releases?per_page=100"


def website(where: str) -> list[dict]:
    """Lines of { day, what, times }."""
    result = subprocess.run(
        ["npx", "--yes", "wrangler@4", "d1", "execute", "kindle-anki-counts", where, "--json",
         "--command", "SELECT day, what, times FROM counts ORDER BY day"],
        cwd=WEBSITE, capture_output=True, text=True, timeout=120,
    )
    if result.returncode != 0:
        raise SystemExit("Cloudflare did not answer:\n" + (result.stderr or result.stdout)[-800:])
    return json.loads(result.stdout[result.stdout.index("["):])[0]["results"]


def github() -> list[tuple[str, int]]:
    request = urllib.request.Request(RELEASES, headers={"User-Agent": "kindle-anki"})
    with urllib.request.urlopen(request, timeout=30) as answer:
        return [(file["name"], file["download_count"]) for release in json.load(answer) for file in release["assets"]]


def table(lines: list[dict], today: str) -> str:
    def since(days: int) -> str:
        return (datetime.fromisoformat(today) - timedelta(days=days - 1)).date().isoformat()

    rows = [("", "today", "7 days", "30 days", "all")]
    whats = sorted({line["what"] for line in lines}, key=lambda what: (what != "update check", what))
    for what in whats:
        own = [line for line in lines if line["what"] == what]
        rows.append((what, *(str(sum(line["times"] for line in own if line["day"] >= start))
                             for start in (since(1), since(7), since(30), ""))))
    wide = max(len(row[0]) for row in rows)
    return "\n".join(row[0].ljust(wide) + "".join(cell.rjust(9) for cell in row[1:]) for row in rows)


def main(args: list[str]) -> None:
    if args not in ([], ["--local"]):
        raise SystemExit(__doc__)
    today = datetime.now(timezone(timedelta(hours=8))).date().isoformat()  # as _worker.js counts
    print("Website\n" + table(website("--local" if args else "--remote"), today))
    try:
        print("\nGitHub, all downloads\n" + "\n".join(f"{times:9}  {name}" for name, times in github()))
    except OSError as problem:
        print(f"\nGitHub did not answer: {problem}")


if __name__ == "__main__":
    main(sys.argv[1:])
