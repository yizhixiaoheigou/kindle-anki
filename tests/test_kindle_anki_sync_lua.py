#!/usr/bin/env python3
"""The plugin's Anki sync module without a network (run_anki_sync.lua), and
its scheduling against recorded Anki answers (run_anki_schedule.lua). Against the real add-on: tests/test_kindle_anki_addon.py. Skips without Lua."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
LUA = shutil.which("lua") or shutil.which("luajit")
REQUIRE_TOOLS = os.environ.get("KINDLE_ANKI_REQUIRE_TOOLS") == "1"


@unittest.skipIf(LUA is None and not REQUIRE_TOOLS, "lua is not available")
class AnkiSyncLuaTests(unittest.TestCase):
    def test_offline_study_and_outbox(self) -> None:
        self.assertIsNotNone(LUA, "lua is required when KINDLE_ANKI_REQUIRE_TOOLS=1")
        with tempfile.TemporaryDirectory(prefix="kindle-anki-sync-") as temp:
            result = subprocess.run(
                [LUA, str(ROOT / "tests/lua_harness/run_anki_sync.lua"), temp],
                capture_output=True, text=True, timeout=60, cwd=str(ROOT))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("ALL OK", result.stdout)

    def test_schedules_like_anki(self) -> None:
        self.assertIsNotNone(LUA, "lua is required when KINDLE_ANKI_REQUIRE_TOOLS=1")
        result = subprocess.run(
            [LUA, str(ROOT / "tests/lua_harness/run_anki_schedule.lua")],
            capture_output=True, text=True, timeout=60, cwd=str(ROOT))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("ALL OK", result.stdout)


if __name__ == "__main__":
    unittest.main()
