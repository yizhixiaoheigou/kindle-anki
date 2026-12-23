"""Anki's default export (zstd, newer database tables) read directly.

The two .apkg files are the same made-up deck exported by Anki with and
without "Support older Anki versions"; see tests/fixtures/make_new_format.py.
"""

from __future__ import annotations

import base64
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))

from kindle_anki_importer import import_apkg, inspect_apkg  # noqa: E402
from kindle_apkg import AnkiImportError  # noqa: E402
from kindle_bundle import write_kindle_bundle  # noqa: E402
from kindle_zstd import ZstdError, decompress  # noqa: E402

FIXTURES = ROOT / "tests" / "fixtures"
NEW, OLD = FIXTURES / "new-format.apkg", FIXTURES / "old-format.apkg"
SAMPLES = json.loads((FIXTURES / "zstd_samples.json").read_text(encoding="utf-8"))
NODE = shutil.which("node")
REQUIRE_TOOLS = os.environ.get("KINDLE_ANKI_REQUIRE_TOOLS") == "1"
WEB = ROOT / "plugin" / "kindleanki.koplugin" / "web"
RUNNER = ROOT / "tests" / "node" / "run_converter.js"


def _damaged_apkg(path: Path) -> None:
    """The new format with an unreadable collection next to Anki's readable
    "please update" placeholder."""

    with zipfile.ZipFile(NEW) as source, zipfile.ZipFile(path, "w") as target:
        for name in source.namelist():
            data = source.read(name)
            target.writestr(name, data[:2000] if name == "collection.anki21b" else data)


def _zip_files(path: Path) -> dict[str, bytes]:
    with zipfile.ZipFile(path) as archive:
        return {name: archive.read(name) for name in archive.namelist() if not name.endswith(".json")}


class NewFormatTests(unittest.TestCase):
    def test_same_cards_as_the_older_format(self) -> None:
        new, old = import_apkg(NEW), import_apkg(OLD)
        self.assertEqual(new.pop("source")["file_name"], "new-format.apkg")
        old.pop("source")
        self.assertEqual(new, old)
        self.assertEqual([deck["name"] for deck in new["decks"]], ["考试::第一章", "考试::第二章"])
        self.assertEqual(new["title"], "考试")
        first = new["cards"][0]
        self.assertEqual((first["front"], first["back"], first["tags"]), ("题 1", "答 1", ["ch1", "重点"]))
        self.assertEqual((first["front_images"][0]["width"], first["front_images"][0]["height"]), (30, 20))
        self.assertIn(["4"], [card.get("expected_answers") for card in new["cards"]])
        self.assertIn("[...]", " ".join(card["front"] for card in new["cards"]))
        self.assertIn("choice", {card["type"] for card in new["cards"]})

    def test_same_note_types_as_the_older_format(self) -> None:
        def by_id(info: dict) -> dict:
            return {model["id"]: model for model in info["models"]}

        new, old = inspect_apkg(NEW), inspect_apkg(OLD)
        self.assertEqual(new["suggested_title"], old["suggested_title"])
        for model_id, model in by_id(old).items():
            self.assertEqual(by_id(new)[model_id], model)

    def test_images_are_written_uncompressed(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kindle-new-format-") as temp:
            files = _zip_files(write_kindle_bundle(import_apkg(NEW), NEW, Path(temp))["zip"])
        self.assertTrue(files)
        for data in files.values():
            self.assertTrue(data.startswith(b"\x89PNG"))

    def test_damaged_collection_is_an_error_not_the_placeholder(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kindle-new-format-") as temp:
            apkg = Path(temp) / "damaged.apkg"
            _damaged_apkg(apkg)
            for read in (inspect_apkg, import_apkg):
                with self.assertRaisesRegex(AnkiImportError, "cannot decompress collection.anki21b"):
                    read(apkg)


class ZstdTests(unittest.TestCase):
    def test_samples(self) -> None:
        for sample in SAMPLES:
            data = decompress(base64.b64decode(sample["zstd"]), 1 << 24)
            self.assertEqual((len(data), hashlib.sha256(data).hexdigest()), (sample["size"], sample["sha256"]))

    def test_output_limit(self) -> None:
        sample = max(SAMPLES, key=lambda item: item["size"])
        data = base64.b64decode(sample["zstd"])
        self.assertEqual(len(decompress(data, sample["size"])), sample["size"])
        with self.assertRaisesRegex(ZstdError, "too large"):
            decompress(data, sample["size"] - 1)

    def test_cut_or_foreign_data(self) -> None:
        data = base64.b64decode(SAMPLES[0]["zstd"])
        for broken in (b"", b"PK\x03\x04 not zstd", data[:-1], data + b"tail"):
            with self.assertRaises(ZstdError):
                decompress(broken, 1 << 24)


@unittest.skipIf(NODE is None and not REQUIRE_TOOLS, "node is not available")
class BrowserTests(unittest.TestCase):
    def setUp(self) -> None:
        self.assertIsNotNone(NODE, "node is required when KINDLE_ANKI_REQUIRE_TOOLS=1")

    def _node(self, *args: object) -> str:
        result = subprocess.run([NODE, *map(str, args)], capture_output=True, text=True, timeout=60)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout

    def test_browser_converter_matches_python(self) -> None:
        ai = {"endpoint": "https://api.example/v1", "model": "demo-model", "api_key": "pack-test-key"}
        with tempfile.TemporaryDirectory(prefix="kindle-new-format-") as temp:
            out, bundle, info = (Path(temp) / name for name in ("pack.json", "pack.zip", "info.json"))
            self._node(RUNNER, NEW, out, bundle)
            self._node(RUNNER, "--inspect", NEW, info)
            package = import_apkg(NEW, ai)
            self.assertEqual(json.loads(out.read_text(encoding="utf-8")), package)
            self.assertEqual(json.loads(info.read_text(encoding="utf-8")), inspect_apkg(NEW))
            python_zip = write_kindle_bundle(package, NEW, Path(temp) / "python")["zip"]
            self.assertEqual(_zip_files(bundle), _zip_files(python_zip))

    def test_browser_zstd_samples(self) -> None:
        script = (
            "const K = require(process.argv[1]), crypto = require('crypto');"
            "const samples = JSON.parse(require('fs').readFileSync(process.argv[2]));"
            "const read = (s, limit) => K.unzstd(new Uint8Array(Buffer.from(s.zstd, 'base64')), limit);"
            "const wrong = samples.filter((s) => {"
            "  const data = read(s, 1 << 24);"
            "  return data.length !== s.size ||"
            "    crypto.createHash('sha256').update(data).digest('hex') !== s.sha256; });"
            "const big = samples.reduce((a, b) => (a.size > b.size ? a : b));"
            "let refused = ''; read(big, big.size);"
            "try { read(big, big.size - 1); } catch (e) { refused = e.message; }"
            "console.log(wrong.length + ' ' + refused);"
        )
        out = self._node("-e", script, WEB / "apkg.js", FIXTURES / "zstd_samples.json")
        self.assertEqual(out.strip(), "0 too large to read")

    def test_damaged_collection_rejects_the_promise(self) -> None:
        """The page only sees errors through .catch; a synchronous throw left
        it stuck on 正在读取…."""
        script = (
            "const c = require(process.argv[1]);"
            "const bytes = require('fs').readFileSync(process.argv[2]);"
            "let p;"
            "try { p = c.inspectApkg(bytes, 'a.apkg'); }"
            "catch (e) { console.log('threw'); process.exit(0); }"
            "p.then(() => console.log('resolved'), (e) => console.log('rejected ' + e.message));"
        )
        with tempfile.TemporaryDirectory(prefix="kindle-new-format-") as temp:
            apkg = Path(temp) / "damaged.apkg"
            _damaged_apkg(apkg)
            out = self._node("-e", script, WEB / "convert.js", apkg)
            with self.assertRaises(AnkiImportError) as python_error:
                inspect_apkg(apkg)
        self.assertEqual(out.strip(), f"rejected {python_error.exception}")


if __name__ == "__main__":
    unittest.main()
