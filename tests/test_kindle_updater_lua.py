#!/usr/bin/env python3
"""Updates of the plugin: signing in packaging/, checking and installing in updater.lua.

A small server plays the website, GitHub and two mirrors, each of which can be
down, lag behind, or tamper with what it hands on.
"""

import http.server
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from urllib.parse import parse_qsl
import zipfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "packaging"))
import sign_release  # noqa: E402

PLUGIN = ROOT / "plugin" / "kindleanki.koplugin"
LUA = shutil.which("lua") or shutil.which("luajit")
REQUIRE_TOOLS = os.environ.get("KINDLE_ANKI_REQUIRE_TOOLS") == "1"
NEW = json.loads((ROOT / "packaging" / "update-notes.json").read_text("utf-8"))["version"]


def zip_folder(target: Path, folder: Path, inside: str) -> None:
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as archive:
        for path in sorted(folder.rglob("*")):
            if path.is_file():
                archive.write(path, f"{inside}/{path.relative_to(folder).as_posix()}")


class World(http.server.BaseHTTPRequestHandler):
    releases: dict[str, Path] = {}
    state: dict[str, str] = {}
    asked: dict[str, int] = {}

    def do_GET(self) -> None:
        place, _, rest = self.path[1:].partition("/")
        if place == "world":
            type(self).state = dict(parse_qsl(rest))
            self.asked.clear()
            return self.reply(b"")
        # A mirror gets the whole address of the file at GitHub.
        name = rest.rsplit("/", 1)[-1]
        state = self.state.get(place, "ok")
        if place == "slow":
            time.sleep(0.8)
        if state == "down":
            return self.reply(b"", 502)
        if state == "page":
            return self.reply(b"<html>Buy our VPN</html>")
        in_release = f"/v{NEW}/" in rest or "latest/download/" in rest or place == "site"
        data = (self.releases.get(state, self.releases["ok"]) / name).read_bytes() if in_release else b""
        if state == "changed" and name.endswith(".zip"):
            data = data[:-30] + bytes(30)
        if state == "cut" and name.endswith(".zip"):
            data = data[: len(data) // 2]
        if state == "crawls" and name.endswith(".zip"):
            return self.crawl(data)
        if state in ("breaks", "deaf"):
            return self.break_off(data, name, state == "breaks")
        self.reply(data)

    def crawl(self, data: bytes) -> None:
        """The first connection hardly moves, the next is a good one."""
        self.asked["crawl"] = times = self.asked.get("crawl", 0) + 1
        self.close_connection = True
        start = re.fullmatch(r"bytes=(\d+)-", self.headers.get("Range", ""))
        rest = data[int(start[1]) if start else 0:]
        self.send_response(206 if start else 200)
        self.send_header("Content-Length", str(len(rest)))
        self.end_headers()
        if times == 1:
            for at in range(0, 200, 10):
                try:
                    self.wfile.write(rest[at:at + 10])
                    time.sleep(0.6)
                except OSError:
                    return
        else:
            self.wfile.write(rest)

    def break_off(self, data: bytes, name: str, continues: bool) -> None:
        """A bad line: the list comes at the fourth try, a zip in pieces, if the server can continue one."""
        self.asked[name] = times = self.asked.get(name, 0) + 1
        start = re.fullmatch(r"bytes=(\d+)-", self.headers.get("Range", ""))
        self.close_connection = True
        if name.endswith(".json"):
            return self.reply(data) if times == 4 else None
        if start and continues:
            data = data[int(start[1]):]
        self.send_response(206 if start and continues else 200)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data if times >= 3 else data[: len(data) // 2])

    def reply(self, data: bytes, status: int = 200) -> None:
        self.send_response(status)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *args: object) -> None:
        pass


@unittest.skipIf((LUA is None or shutil.which("openssl") is None) and not REQUIRE_TOOLS, "lua or openssl is not available")
class UpdaterTests(unittest.TestCase):
    def setUp(self) -> None:
        temp = tempfile.TemporaryDirectory(prefix="kindle-update-")
        self.addCleanup(temp.cleanup)
        self.temp = Path(temp.name)

    def key(self, name: str) -> tuple[str, str]:
        public = self.temp / f"{name}.lua"
        public.write_text('return ""\n', "utf-8")
        path = self.temp / f"{name}.pem"
        sign_release.new_key(path, public)
        self.assertEqual(path.stat().st_mode & 0o077, 0)
        return str(path), re.search(r'"([0-9a-f]+)"', public.read_text("utf-8")).group(1)

    def plugin(self, name: str, version: str) -> Path:
        folder = self.temp / name
        (folder / "web").mkdir(parents=True)
        (folder / "_meta.lua").write_text(f'return {{\n    version = "{version}",\n}}\n', "utf-8")
        (folder / "main.lua").write_text(f"-- {version}", "utf-8")
        (folder / "web" / "index.html").write_text("new page", "utf-8")
        return folder

    def release(self, name: str, version: str, key: str) -> Path:
        out = self.temp / name
        out.mkdir()
        plugin = self.plugin(f"{name}-plugin", version)
        sign_release.sign_folder("plugin", plugin, version, key)
        zip_folder(out / f"kindleanki.koplugin-v{version}.zip", plugin, "kindleanki.koplugin")
        engine = self.temp / f"{name}-engine"
        engine.mkdir()
        (engine / "kindle-anki-engine").write_text("new engine", "utf-8")
        sign_release.sign_folder("engine", engine, version, key)
        zip_folder(out / f"kindle-anki-engine-v{version}.zip", engine, "kindle-anki/engine")
        notes = self.temp / "notes.json"
        notes.write_text(json.dumps({"version": version, "zh": ["新"], "en": ["new"]}), "utf-8")
        before, sign_release.NOTES = sign_release.NOTES, notes
        try:
            sign_release.manifest(out, version, key, engine / "kindle-anki-engine")
        finally:
            sign_release.NOTES = before
        return out

    def files(self, good: Path, forged: Path, key: str) -> None:
        out = self.temp / "files"
        out.mkdir()
        name = f"kindleanki.koplugin-v{NEW}.zip"
        shutil.copy(good / name, out / "good.zip")
        shutil.copy(good / f"kindle-anki-engine-v{NEW}.zip", out / "engine.zip")
        shutil.copy(forged / name, out / "forged.zip")
        (out / "cut.zip").write_bytes((good / name).read_bytes()[:300])
        source = self.temp / "good-plugin"
        for case in ("changed", "extra", "missing", "unsigned", "swapped"):
            folder = self.temp / f"case-{case}"
            shutil.copytree(source, folder)
            if case == "changed":
                (folder / "main.lua").write_text("os.execute('rm -rf /')", "utf-8")
            elif case == "extra":
                (folder / "ai.lua").write_text("-- not listed", "utf-8")
            elif case == "missing":
                (folder / "web" / "index.html").unlink()
            elif case == "unsigned":
                (folder / "release.json").unlink()
            else:  # Ours, but about something else.
                shutil.copy(self.temp / "good-engine" / "release.json", folder / "release.json")
            zip_folder(out / f"{case}.zip", folder, "kindleanki.koplugin")
        with zipfile.ZipFile(out / "pack.zip", "w") as archive:
            archive.writestr("a.kindle-anki.json", "{}")

    def test_updates_end_to_end(self) -> None:
        self.assertIsNotNone(LUA, "lua is required when KINDLE_ANKI_REQUIRE_TOOLS=1")
        self.assertIsNotNone(shutil.which("openssl"), "openssl is required when KINDLE_ANKI_REQUIRE_TOOLS=1")
        key, public = self.key("ours")
        other, _ = self.key("theirs")
        good, forged = self.release("good", NEW, key), self.release("forged", NEW, other)
        old = self.release("old", "0.2.5", key)
        World.releases = {"ok": good, "forged": forged, "old": old}
        self.files(good, forged, key)
        installed = self.plugin("plugins/kindleanki.koplugin", "0.2.0")
        (installed / "gone.lua").write_text("old", "utf-8")
        (self.temp / "data").mkdir()
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), World)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        result = subprocess.run(
            [LUA, str(ROOT / "tests" / "lua_harness" / "run_updater.lua"), str(self.temp),
             f"http://127.0.0.1:{server.server_port}", public, NEW],
            capture_output=True, text=True, timeout=120, cwd=str(ROOT),
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("ALL OK", result.stdout)

    def test_the_key_is_made_once_and_must_match(self) -> None:
        key, _ = self.key("ours")
        with self.assertRaises(SystemExit):
            sign_release.new_key(Path(key), self.temp / "ours.lua")
        with self.assertRaises(SystemExit):
            sign_release.new_key(self.temp / "second.pem", self.temp / "ours.lua")
        result = subprocess.run(
            [sys.executable, str(ROOT / "packaging" / "sign_release.py"), "manifest", str(self.temp), NEW],
            capture_output=True, text=True, env={**os.environ, "KINDLE_ANKI_RELEASE_KEY": key},
        )
        self.assertIn("not the public half", result.stderr)

    def test_a_version_must_be_the_plugins_own(self) -> None:
        key, _ = self.key("ours")
        with self.assertRaises(SystemExit):
            sign_release.sign_folder("plugin", self.plugin("p", "0.2.0"), "0.3.0", key)


class UpdateTextTests(unittest.TestCase):
    def test_every_text_has_its_chinese(self) -> None:
        catalog = (PLUGIN / "i18n.lua").read_text("utf-8")
        for text in re.findall(r'_\("((?:[^"\\]|\\.)*)"\)', (PLUGIN / "updatescreen.lua").read_text("utf-8")):
            self.assertIn(f'["{text}"] =', catalog)


if __name__ == "__main__":
    unittest.main()
