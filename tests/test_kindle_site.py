"""The website: put together with the released files, and checked as Kindles see it."""

from __future__ import annotations

import contextlib
import hashlib
import importlib.util
import io
import json
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("assemble_site", ROOT / "scripts" / "assemble-site.py")
site = importlib.util.module_from_spec(spec)
spec.loader.exec_module(site)


class SiteTests(unittest.TestCase):
    def setUp(self) -> None:
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.release = Path(folder.name) / "release"
        self.out = Path(folder.name) / "site"
        self.release.mkdir()
        addon = json.loads((ROOT / "anki-addon/kindle_anki_sync/manifest.json").read_text("utf-8"))["human_version"]
        self.plugin = "kindleanki.koplugin-v9.8.7.zip"
        self.addon = f"kindle-anki-sync-v{addon}.ankiaddon"
        for name in (self.plugin, self.addon, "Kindle-Anki-converter-v9.8.7.html", "kindleanki.koplugin-v9.8.6.zip"):
            (self.release / name).write_bytes(name.encode() * 50)

    def assemble(self) -> dict:
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            site.assemble("9.8.7", self.release, self.out)
        page = (self.out / "index.html").read_text("utf-8")
        return json.loads(re.search(r'id="release-files">(.*?)</script>', page).group(1))

    def sign(self, name: str, text: bytes) -> None:
        content = {"plugin": {"name": name, "sha256": hashlib.sha256(text).hexdigest()}}
        (self.release / "update.json").write_text(json.dumps(content), "utf-8")

    def test_page_lists_the_files_that_are_there(self) -> None:
        listed = self.assemble()
        self.assertEqual(sorted(listed), ["addon", "converter", "plugin"])
        self.assertEqual(listed["plugin"]["version"], "9.8.7")
        for entry in listed.values():
            self.assertEqual((self.out / "download" / entry["name"]).stat().st_size, entry["size"])
        self.assertFalse((self.out / "download" / "kindleanki.koplugin-v9.8.6.zip").exists())
        self.assertFalse((self.out / "download" / "update.json").exists())

    def test_update_json_has_to_fit_the_zip(self) -> None:
        self.sign(self.plugin, (self.release / self.plugin).read_bytes())
        self.assemble()
        self.assertTrue((self.out / "download" / "update.json").exists())
        self.sign(self.plugin, b"another build")
        with self.assertRaises(SystemExit):
            self.assemble()

    def test_missing_or_too_large_files_stop_it(self) -> None:
        with (self.release / self.addon).open("wb") as file:
            file.truncate(site.MAX_BYTES + 1)
        with self.assertRaises(SystemExit):
            self.assemble()
        (self.release / self.addon).unlink()
        with self.assertRaises(SystemExit):
            self.assemble()

    def test_same_address_as_in_the_plugin(self) -> None:
        updater = (ROOT / "plugin/kindleanki.koplugin/updater.lua").read_text("utf-8")
        self.assertRegex(updater, r'Updater\.SITE = "https://[^"/]+/download/"')
        # Without it Pages answers a missing file with the front page.
        self.assertTrue((ROOT / "site" / "404.html").is_file())
        headers = (ROOT / "site" / "_headers").read_text("utf-8")
        self.assertIn("/download/update.json", headers)
        # Else Cloudflare adds its statistics script to the pages and to the offline converter.
        self.assertRegex(headers, r"(?m)^/\*\n  Cache-Control: .*\bno-transform$")
        # The front page may have it, as its footer says; the check looks past it there only.
        beacon = b'<script type="module" src="https://static.cloudflareinsights.com/beacon.min.js/v1" data-cf-beacon=\'{"r":1}\'></script>\n'
        self.assertEqual(site.STATISTICS.sub(b"", b"<p>a</p>\n" + beacon + b"</body>"), b"<p>a</p>\n</body>")

    @unittest.skipIf(shutil.which("node") is None and os.environ.get("KINDLE_ANKI_REQUIRE_TOOLS") != "1", "node is not available")
    def test_counting(self) -> None:
        result = subprocess.run(["node", str(ROOT / "tests" / "node" / "run_site_worker.mjs")], capture_output=True, text=True, timeout=60)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("ALL OK", result.stdout)
        # Downloads do not go through it, so it cannot break them.
        routes = json.loads((ROOT / "site" / "_routes.json").read_text("utf-8"))
        self.assertEqual(routes["include"], ["/count", "/download/update.json"])

    def test_table_of_counts(self) -> None:
        spec = importlib.util.spec_from_file_location("site_counts", ROOT / "scripts" / "site-counts.py")
        counts = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(counts)
        lines = [{"day": day, "what": what, "times": times} for day, what, times in (
            ("2026-01-01", "a.zip", 100), ("2026-12-19", "a.zip", 10), ("2026-12-20", "a.zip", 5), ("2026-12-26", "a.zip", 2),
            ("2026-12-26", "update check", 3))]
        rows = [row.split() for row in counts.table(lines, "2026-12-26").splitlines()]
        self.assertEqual(rows[1:], [["update", "check", "3", "3", "3", "3"], ["a.zip", "2", "7", "17", "117"]])

    def test_page_and_script_say_the_same_in_chinese(self) -> None:
        page = (ROOT / "site" / "index.html").read_text("utf-8")
        script = (ROOT / "site" / "main.js").read_text("utf-8")
        chinese = script[script.index("    zh: {"):script.index("\n    en: {")]
        english = script[script.index("\n    en: {"):]
        for key in set(re.findall(r'data-i18n="(\w+)"', page)):
            self.assertRegex(chinese, rf"\b{key}: ")
            self.assertRegex(english, rf"\b{key}: ")
        for key in ("hero_meta", "faq3_a", "dl_sub"):
            text = re.search(rf'\b{key}: "([^"]*)"', chinese).group(1)
            self.assertIn(text, page)


if __name__ == "__main__":
    unittest.main()
