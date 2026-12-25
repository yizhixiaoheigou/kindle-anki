#!/usr/bin/env python3
"""The nine-key Pinyin keyboard: its word list, and run_ninekey.lua.

The Lua part skips when no interpreter is available.
"""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import unittest

ROOT = Path(__file__).resolve().parents[1]
HARNESS = ROOT / "tests" / "lua_harness" / "run_ninekey.lua"
FOLDER = ROOT / "plugin" / "kindleanki.koplugin" / "ninekey"
sys.path.insert(0, str(ROOT / "packaging"))

import build_ninekey_words  # noqa: E402

LUA = shutil.which("lua") or shutil.which("luajit")
# CI sets KINDLE_ANKI_REQUIRE_TOOLS=1 so a missing interpreter fails the run
# instead of skipping these tests silently.
REQUIRE_TOOLS = os.environ.get("KINDLE_ANKI_REQUIRE_TOOLS") == "1"


class NineKeyWordsTests(unittest.TestCase):
    def test_list_is_sorted_as_the_keyboard_searches_it(self) -> None:
        lines = (FOLDER / "words.txt").read_bytes().split(b"\n")
        self.assertEqual(lines.pop(), b"")
        keys = [line.split(b"\t")[0] + b"\t" for line in lines]
        self.assertEqual(keys, sorted(keys))
        self.assertTrue(all(line.count(b"\t") == 3 for line in lines))

    def test_licence_goes_along(self) -> None:
        text = (FOLDER / "LICENSE.txt").read_text(encoding="utf-8")
        self.assertIn("rime-pinyin-simp", text)
        self.assertIn("Apache License", text)
        script = (ROOT / "packaging" / "make_release_zips.sh").read_text(encoding="utf-8")
        self.assertIn("kindleanki.koplugin/ninekey", script)

    def test_build(self) -> None:
        source = "# comment\n...\n我\two\t9\n喔\two\t3\n我们\two men\t5\n女\tnü\t2\n坏\tbad 1\t1\n"
        self.assertEqual(
            build_ninekey_words.build(source),
            "68\t女\tnv\t2\n96\t我\two\t9\n96\t喔\two\t3\n96636\t我们\two men\t5\n",
        )
        many = "".join(f"字{index}\two men\t{index}\n" for index in range(61))
        built = build_ninekey_words.build(many).splitlines()
        self.assertEqual(built[0], "9*\t字60\two men\t60")
        self.assertEqual(sum(line.startswith("9*") for line in built), build_ninekey_words.NAMED)


@unittest.skipIf(LUA is None and not REQUIRE_TOOLS, "lua is not available")
class NineKeyLuaTests(unittest.TestCase):
    def test_words_and_keys(self) -> None:
        self.assertIsNotNone(LUA, "lua is required when KINDLE_ANKI_REQUIRE_TOOLS=1")
        result = subprocess.run([LUA, str(HARNESS)], capture_output=True, text=True, timeout=60, cwd=str(ROOT))
        self.assertEqual(result.returncode, 0, "lua harness failed:\n" + result.stdout + "\n" + result.stderr)
        self.assertIn("ALL OK", result.stdout)
        self.assertNotIn("FAIL", result.stdout)


if __name__ == "__main__":
    unittest.main()
