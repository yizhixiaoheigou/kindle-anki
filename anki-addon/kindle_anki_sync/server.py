# Kindle Anki sync add-on: the LAN server devices talk to.
# Copyright (c) 2026 yizhixiaoheigou. License: AGPL-3.0-or-later.
"""HTTP on port 8768; the protocol is docs/SYNC_PROTOCOL.md.

Standard library only. ``service`` does the work, so this file knows nothing
about Anki. A device pairs once with a code shown in Anki and then sends its
own token with every request.
"""

from __future__ import annotations

import hashlib
import hmac
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import secrets
import threading
import time
from typing import Any
from urllib.parse import urlsplit

PROTOCOL = 1
DEFAULT_PORT = 8768
MAX_BODY_BYTES = 8 * 1024 * 1024
MAX_WRONG_CODES = 5
CODE_LIFETIME = 10 * 60


class ServiceError(Exception):
    """A refusal with a stable code for the device and text for people."""

    def __init__(self, status: int, code: str, message: str) -> None:
        super().__init__(message)
        self.status, self.code = status, code


class Devices:
    """Paired devices. Only a hash of each token is stored."""

    def __init__(self, path: str | Path) -> None:
        self.path = Path(path)
        self._lock = threading.Lock()
        self._code: str | None = None
        self._expires = 0.0
        self._wrong = 0
        try:
            loaded = json.loads(self.path.read_text(encoding="utf-8"))
            self._devices = {str(k): dict(v) for k, v in loaded.items()}
        except (OSError, ValueError, AttributeError, TypeError):
            self._devices = {}

    def new_code(self) -> str:
        with self._lock:
            self._code = f"{secrets.randbelow(1_000_000):06d}"
            self._expires, self._wrong = time.monotonic() + CODE_LIFETIME, 0
            return self._code

    def open_code(self) -> str | None:
        """The code that a device can pair with now, if there is one."""
        with self._lock:
            return self._code if time.monotonic() <= self._expires else None

    def pair(self, code: str, name: str) -> str:
        with self._lock:
            if self._code is None or time.monotonic() > self._expires:
                self._code = None
                raise ServiceError(403, "pairing_closed", "open Kindle Anki in Anki to get a pairing code")
            if not hmac.compare_digest(code.encode("utf-8"), self._code.encode("utf-8")):
                self._wrong += 1
                if self._wrong >= MAX_WRONG_CODES:
                    self._code = None
                raise ServiceError(403, "wrong_code", "the pairing code does not match")
            self._code = None
            token = secrets.token_hex(24)
            self._devices[_digest(token)] = {"name": name[:60] or "Kindle", "paired": int(time.time())}
            self._save()
            return token

    def find(self, token: str) -> str | None:
        """Which paired device sends this token (its key), or None."""
        key = _digest(token)
        with self._lock:
            return key if key in self._devices else None

    def note_sync(self, key: str) -> None:
        """Remember when a device last synced: it tells two Kindles apart."""
        with self._lock:
            if key in self._devices:
                self._devices[key]["synced"] = int(time.time())
                try:
                    self._save()
                except OSError:
                    pass  # The sync itself is done; the window only shows an older time.

    def list(self) -> list[tuple[str, dict[str, Any]]]:
        with self._lock:
            return [(key, dict(value)) for key, value in self._devices.items()]

    def remove(self, key: str) -> None:
        with self._lock:
            if self._devices.pop(key, None) is not None:
                self._save()

    def _save(self) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        temporary = self.path.with_suffix(".tmp")
        descriptor = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(descriptor, "w", encoding="utf-8") as file:
            json.dump(self._devices, file, ensure_ascii=False)
        os.replace(temporary, self.path)


def _digest(token: str) -> str:
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


class SyncServer:
    def __init__(self, service: Any, devices: Devices, port: int = DEFAULT_PORT, host: str = "") -> None:
        self._http = _Server((host, port), _Handler)
        self._http.service, self._http.devices = service, devices
        # One sync at a time: two devices must not interleave their reviews.
        self._http.sync_lock = threading.Lock()
        self.port = self._http.server_address[1]

    def start(self) -> None:
        threading.Thread(target=self._http.serve_forever, name="kindle-anki-sync", daemon=True).start()

    def stop(self) -> None:
        self._http.shutdown()
        self._http.server_close()


class _Server(ThreadingHTTPServer):
    daemon_threads = True
    # On Windows this would share the port with another program unnoticed.
    allow_reuse_address = os.name != "nt"
    service: Any
    devices: Devices
    sync_lock: threading.Lock


class _Handler(BaseHTTPRequestHandler):
    server: _Server
    timeout = 60

    def log_message(self, format: str, *args: Any) -> None:
        return

    def do_GET(self) -> None:
        self._answer(self._get)

    def do_POST(self) -> None:
        self._answer(self._post)

    def _answer(self, handler: Any) -> None:
        try:
            handler(urlsplit(self.path).path)
        except ServiceError as error:
            self._json(error.status, {"error": error.code, "message": str(error)})
        except (BrokenPipeError, ConnectionError, TimeoutError):
            self.close_connection = True
        except Exception as error:  # a device must get an answer, not a dropped line
            self._json(500, {"error": "failed", "message": f"{type(error).__name__}: {error}"[:300]})

    def _get(self, path: str) -> None:
        if path == "/v1/info":
            self._json(200, {"app": "kindle-anki-sync", "protocol": PROTOCOL})
            return
        self._require_token()
        if path == "/v1/decks":
            self._json(200, self.server.service.decks())
        elif path.startswith("/v1/media/"):
            body = self.server.service.media(path[len("/v1/media/"):])
            if body is None:
                raise ServiceError(404, "not_found", "no such image in the last cards")
            self._send(200, "application/octet-stream", body)
        else:
            raise ServiceError(404, "not_found", "unknown address")

    def _post(self, path: str) -> None:
        if path == "/v1/pair":
            body = self._body()
            token = self.server.devices.pair(str(body.get("code") or "").strip(), str(body.get("name") or ""))
            self._json(200, {"token": token, "protocol": PROTOCOL})
        elif path == "/v1/sync":
            device = self._require_token()
            body = self._body()
            if body.get("protocol") != PROTOCOL:
                raise ServiceError(400, "protocol", "update Kindle Anki on the device or in Anki")
            with self.server.sync_lock:
                reply = self.server.service.sync(body, device)
                self.server.devices.note_sync(device)
                self._json(200, reply)
        elif path == "/v1/cards":
            self._require_token()
            self._json(200, self.server.service.cards(self._body()))
        else:
            raise ServiceError(404, "not_found", "unknown address")

    def _require_token(self) -> str:
        scheme, _, token = (self.headers.get("Authorization") or "").partition(" ")
        device = self.server.devices.find(token.strip()) if scheme == "Bearer" else None
        if device is None:
            raise ServiceError(401, "not_paired", "pair this device in Anki first")
        return device

    def _body(self) -> dict[str, Any]:
        # JSON only: other websites cannot send that type here unasked.
        if (self.headers.get("Content-Type") or "").split(";")[0].strip().lower() != "application/json":
            raise ServiceError(415, "bad_request", "send application/json")
        try:
            length = int(self.headers.get("Content-Length") or "")
        except ValueError:
            raise ServiceError(411, "bad_request", "content-length required") from None
        if not 0 <= length <= MAX_BODY_BYTES:
            self.close_connection = True
            raise ServiceError(413, "too_large", "request is too large")
        raw = self.rfile.read(length)
        try:
            body = json.loads(raw)
        except ValueError:
            body = None
        if not isinstance(body, dict):
            raise ServiceError(400, "bad_request", "send a JSON object")
        return body

    def _json(self, status: int, payload: dict[str, Any]) -> None:
        self._send(status, "application/json; charset=utf-8",
                   json.dumps(payload, ensure_ascii=False).encode("utf-8"))

    def _send(self, status: int, content_type: str, body: bytes) -> None:
        try:
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("X-Content-Type-Options", "nosniff")
            self.end_headers()
            self.wfile.write(body)
        except OSError:
            self.close_connection = True
