#!/usr/bin/env python3
"""Host coverage for the LAN pack server used by Wi-Fi import."""

from __future__ import annotations

import json
from pathlib import Path
import sys
import tempfile
import threading
import unittest
from unittest import mock
import urllib.error
from urllib.request import urlopen

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))

import kindle_pack_server  # noqa: E402
from kindle_pack_server import (  # noqa: E402
    MAX_AI_ATTEMPTS,
    is_lan_ip,
    list_packs,
    new_pairing_code,
    safe_zip_name,
    set_pairing_code,
    start_pack_server,
)


class KindlePackServerTests(unittest.TestCase):
    def test_lan_ip_skips_vpn_and_loopback(self) -> None:
        self.assertTrue(is_lan_ip("192.168.5.35"))
        self.assertFalse(is_lan_ip("198.18.0.1"))
        self.assertFalse(is_lan_ip("127.0.0.1"))

    def test_windows_own_ipconfig_is_left_alone(self) -> None:
        # Its Chinese answer to the Mac's options cannot be decoded in Anki.
        garbled = UnicodeDecodeError("utf-8", b"\xb4\xed", 0, 1, "invalid start byte")
        way_out = mock.MagicMock()
        way_out.getsockname.return_value = ("192.168.5.75", 1)
        others = [(None, None, None, "", ("192.168.56.1", 0))]
        with mock.patch.object(sys, "platform", "win32"), \
                mock.patch.object(kindle_pack_server.subprocess, "check_output", side_effect=garbled), \
                mock.patch.object(kindle_pack_server.socket, "socket", return_value=way_out), \
                mock.patch.object(kindle_pack_server.socket, "getaddrinfo", return_value=others):
            self.assertEqual(kindle_pack_server.lan_ip(), "192.168.5.75")
            way_out.getsockname.return_value = ("198.18.0.1", 1)
            self.assertEqual(kindle_pack_server.lan_ip(), "192.168.56.1")

    def test_safe_zip_name_rejects_path_escape(self) -> None:
        self.assertEqual(safe_zip_name("demo.folo-kindle.zip"), "demo.folo-kindle.zip")
        self.assertEqual(safe_zip_name("demo.kindle-anki.zip"), "demo.kindle-anki.zip")
        self.assertIsNone(safe_zip_name("../demo.folo-kindle.zip"))
        self.assertIsNone(safe_zip_name("demo.json"))

    def test_lists_and_serves_zip(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kindle-share-") as temp:
            root = Path(temp)
            payload = b"kindle-zip-bytes"
            (root / "一建管理专题聚焦.folo-kindle.zip").write_bytes(payload)
            (root / "alpha.kindle-anki.zip").write_bytes(b"new-zip")
            (root / "ignore.txt").write_text("no", encoding="utf-8")
            listed = list_packs(root)
            names = [item["name"] for item in listed]
            self.assertEqual(names, ["alpha.kindle-anki.zip", "一建管理专题聚焦.folo-kindle.zip"])
            self.assertEqual([item["id"] for item in listed], [0, 1])
            server, _holder = start_pack_server(root, 0)
            port = int(server.server_address[1])
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                with urlopen(f"http://127.0.0.1:{port}/packs", timeout=3) as response:
                    body = json.loads(response.read().decode("utf-8"))
                self.assertTrue(body["ok"])
                self.assertEqual(body["packs"][0]["name"], "alpha.kindle-anki.zip")
                self.assertEqual(body["packs"][0]["id"], 0)
                self.assertEqual(body["packs"][1]["id"], 1)
                with urlopen(f"http://127.0.0.1:{port}/packs/1", timeout=3) as response:
                    self.assertEqual(response.read(), payload)
            finally:
                server.shutdown()
                server.server_close()

    def test_ai_settings_needs_pairing_code(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kindle-ai-") as temp:
            config = {
                "endpoint": "https://api.test/v1",
                "model": "demo-model",
                "api_key": "sk-secret",
                "system_prompt": "",
            }
            server, holder = start_pack_server(Path(temp), 0)
            set_pairing_code(holder, "1234")
            holder["ai_config"] = config
            port = int(server.server_address[1])
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                with self.assertRaises(urllib.error.HTTPError) as missing:
                    urlopen(f"http://127.0.0.1:{port}/ai-settings", timeout=3)
                self.assertEqual(missing.exception.code, 403)
                with self.assertRaises(urllib.error.HTTPError) as wrong:
                    urlopen(f"http://127.0.0.1:{port}/ai-settings?code=0000", timeout=3)
                self.assertEqual(wrong.exception.code, 403)
                with urlopen(f"http://127.0.0.1:{port}/ai-settings?code=1234", timeout=3) as response:
                    payload = json.loads(response.read().decode("utf-8"))
                self.assertEqual(payload["api_key"], "sk-secret")
                self.assertEqual(payload["endpoint"], "https://api.test/v1")
            finally:
                server.shutdown()
                server.server_close()

    def test_ai_settings_locks_after_wrong_codes(self) -> None:
        # A 4-digit code without a lockout falls to a LAN brute force and
        # leaks the API key.
        with tempfile.TemporaryDirectory(prefix="kindle-ai-lock-") as temp:
            server, holder = start_pack_server(Path(temp), 0)
            set_pairing_code(holder, "1234")
            holder["ai_config"] = {"endpoint": "https://api.test/v1", "model": "m",
                                   "api_key": "sk-secret", "system_prompt": ""}
            port = int(server.server_address[1])
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()

            def status(code: str) -> int:
                try:
                    with urlopen(f"http://127.0.0.1:{port}/ai-settings?code={code}", timeout=3) as response:
                        return response.status
                except urllib.error.HTTPError as error:
                    return error.code

            try:
                for attempt in range(MAX_AI_ATTEMPTS):
                    self.assertEqual(status(f"{attempt:04d}"), 403)
                # Locked: even the right code is refused now.
                self.assertEqual(status("1234"), 429)
                set_pairing_code(holder, "5678")
                self.assertEqual(status("1234"), 403)
                self.assertEqual(status("5678"), 200)
            finally:
                server.shutdown()
                server.server_close()

    def test_pairing_codes_are_four_digits(self) -> None:
        codes = {new_pairing_code() for _ in range(50)}
        for code in codes:
            self.assertRegex(code, r"^\d{4}$")
        self.assertGreater(len(codes), 1)


if __name__ == "__main__":
    unittest.main()
