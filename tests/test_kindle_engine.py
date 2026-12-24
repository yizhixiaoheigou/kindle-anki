#!/usr/bin/env python3
"""kindle-engine/ against Anki's own sync server, run on this machine. Never
talks to AnkiWeb.

Needs the ``anki`` package and KINDLE_ANKI_ENGINE=<path of a build for this
machine>; skips without them.
"""

from __future__ import annotations

from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import shutil
import socket
import sqlite3
import struct
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request
import zlib

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "tools"), str(ROOT / "anki-addon")]

try:
    from anki.collection import Collection
    from anki.cards import FSRSMemoryState  # noqa: F401  only works after the line above
except ImportError:
    Collection = None
if Collection is not None:
    from kindle_anki_sync import engine as addon

BINARY = os.environ.get("KINDLE_ANKI_ENGINE")
LUA = shutil.which("luajit") or shutil.which("lua")
TOKEN = "0123456789abcdef0123"
DAY = 86400


def picture(width: int, height: int) -> bytes:
    def chunk(kind: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    rows = b"".join(b"\0" + bytes(width) for _ in range(height))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 0, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


def free_port() -> int:
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        return probe.getsockname()[1]


def ms(seconds_ago: float = 0) -> int:
    return int((time.time() - seconds_ago) * 1000)


@unittest.skipIf(Collection is None or not BINARY, "needs anki and KINDLE_ANKI_ENGINE")
class EngineTests(unittest.TestCase):
    def setUp(self) -> None:
        self.dir = Path(tempfile.mkdtemp(prefix="kindle-engine-"))
        self.addCleanup(shutil.rmtree, self.dir, True)
        self.server_port = free_port()
        self.start_server()
        self.server = f"http://127.0.0.1:{self.server_port}/"
        self.col = self.desk("desk")
        self.deck = self.col.decks.id("Exam")
        self.uids = 0
        self.process = None

    def start_server(self) -> None:
        self.server_process = self.run_process(
            [sys.executable, "-m", "anki.syncserver"],
            {"SYNC_USER1": "me:secret", "SYNC_USER2": "you:secret", "SYNC_HOST": "127.0.0.1",
             "SYNC_USER3": "Me:secret", "SYNC_PORT": str(self.server_port), "SYNC_BASE": str(self.dir / "server"), "RUST_LOG": "error"},
            subprocess.DEVNULL)
        for _ in range(200):
            with socket.socket() as probe:
                if probe.connect_ex(("127.0.0.1", self.server_port)) == 0:
                    return
            time.sleep(0.05)
        self.fail("the sync server did not start")

    def run_process(self, command, env, stdout) -> subprocess.Popen:
        process = subprocess.Popen(command, env={**os.environ, **env}, stdout=stdout, stderr=self.log(), text=True)

        def stop():
            process.kill()
            process.wait()
            if process.stdout:
                process.stdout.close()

        self.addCleanup(stop)
        return process

    def log(self):
        file = (self.dir / "log").open("a")
        self.addCleanup(file.close)
        return file

    # -- the owner's Anki --------------------------------------------------

    def desk(self, name: str) -> Collection:
        col = Collection(str(self.dir / f"{name}.anki2"))
        self.addCleanup(lambda: col.close() if col.db else None)
        return col

    def add(self, front: str = "q", back: str = "a", deck=None, model: str = "Basic") -> int:
        note = self.col.new_note(self.col.models.by_name(model))
        note.fields[0], note.fields[1] = front, back
        self.col.add_note(note, deck or self.deck)
        return note.card_ids()[0]

    def mature(self, card_id: int, due: int = 0, ivl: int = 10) -> None:
        card = self.col.get_card(card_id)
        card.type = card.queue = 2
        card.ivl, card.due, card.factor, card.reps = ivl, self.col.sched.today + due, 2500, 3
        self.col.update_card(card)

    def upload(self, col=None, user: str = "me") -> None:
        col = col or self.col
        self.auth = col.sync_login(user, "secret", self.server)
        col.close_for_full_sync()
        col.full_upload_or_download(auth=self.auth, server_usn=None, upload=True)
        col.reopen(after_full_sync=True)

    def relay(self) -> None:
        """From now on the Kindle reaches the server through here. `self.meets`
        is called with the number of every exchange that begins, and may do
        something on another device first, or return True to break it off."""

        test, self.meetings, self.meets = self, 0, lambda number: False
        behind = self.server_port

        class Relay(BaseHTTPRequestHandler):
            def log_message(self, *_args) -> None:
                pass

            def do_POST(self) -> None:
                body = b""
                if self.headers.get("Transfer-Encoding") == "chunked":
                    while size := int(self.rfile.readline(), 16):
                        body += self.rfile.read(size)
                        self.rfile.readline()
                    self.rfile.readline()
                    del self.headers["Transfer-Encoding"]
                else:
                    body = self.rfile.read(int(self.headers["Content-Length"]))
                del self.headers["Content-Length"]
                if self.path.endswith("/meta"):
                    test.meetings += 1
                    if test.meets(test.meetings):
                        return self.send_error(503)
                there = HTTPConnection("127.0.0.1", behind, timeout=20)
                there.request("POST", self.path, body, dict(self.headers))
                reply = there.getresponse()
                data = reply.read()
                there.close()
                self.send_response(reply.status)
                for name, value in reply.getheaders():
                    if name.lower() not in ("connection", "transfer-encoding", "content-length"):
                        self.send_header(name, value)
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)

        relay = ThreadingHTTPServer(("127.0.0.1", 0), Relay)
        threading.Thread(target=relay.serve_forever, daemon=True).start()
        self.addCleanup(relay.server_close)
        self.addCleanup(relay.shutdown)
        self.kindles_server = f"http://127.0.0.1:{relay.server_port}/"

    def sync_desk(self, media: bool = False) -> None:
        reply = self.col.sync_collection(self.auth, False)
        self.assertIn(reply.required, (reply.NO_CHANGES, reply.NORMAL_SYNC))
        if media:
            self.col.sync_media(self.auth)
            while self.col.media_sync_status().active:
                time.sleep(0.02)

    # -- the Kindle's engine -----------------------------------------------

    def start(self, folder: str = "kindle", **env: str) -> None:
        env.setdefault("TZ", "UTC")  # as most Kindles
        self.stop()
        self.port = free_port()
        self.process = self.run_process(
            [BINARY, "--dir", str(self.dir / folder), "--port", str(self.port)],
            {"KINDLE_ANKI_TOKEN": TOKEN, **env}, subprocess.PIPE)
        self.assertEqual(self.process.stdout.readline(), f"ready {self.port}\n", (self.dir / "log").read_text())

    def stop(self) -> None:
        if self.process:
            self.process.kill()
            self.process.wait()

    def call(self, path: str, body=None, token: str = TOKEN):
        request = urllib.request.Request(
            f"http://127.0.0.1:{self.port}{path}", headers={"Authorization": f"Bearer {token}"},
            data=None if body is None else json.dumps(body).encode())
        try:
            with urllib.request.urlopen(request, timeout=30) as reply:
                status, raw, kind = reply.status, reply.read(), reply.headers["Content-Type"]
        except urllib.error.HTTPError as error:
            with error:
                status, raw, kind = error.code, error.read(), error.headers["Content-Type"]
        return status, json.loads(raw) if kind == "application/json" else raw

    def login(self, user: str = "me", password: str = "secret"):
        return self.call("/v1/login", {"server": getattr(self, "kindles_server", self.server), "user": user, "password": password})

    def sync(self, *reviews, decks=None) -> dict:
        status, reply = self.call("/v1/sync", {
            "protocol": 1, "reviews": list(reviews), "decks": [str(deck) for deck in decks or [self.deck]],
            "full": True})
        self.assertEqual(status, 200, reply)
        return reply

    def results(self, *reviews) -> list[str]:
        return [item["result"] for item in self.sync(*reviews)["results"]]

    def review(self, card_id: int, rating: int = 3, ago: float = 0, base: int = 0, **extra) -> dict:
        self.uids += 1
        return {"uid": f"u{self.uids}", "card": str(card_id), "rating": rating, "at": str(ms(ago) + self.uids),
                "took": 4000, "base": str(base), **extra}

    def rows(self, col) -> tuple:
        return (
            col.db.all("select id, did, type, queue, due, ivl, factor, reps, lapses, left, odue, odid, data"
                       " from cards order by id"),
            col.db.all("select id, cid, ease, ivl, lastIvl, factor, time, type from revlog order by id"),
        )

    # ----------------------------------------------------------------------

    def test_the_numbers_of_ankis_backend(self) -> None:
        import anki._backend_generated as generated
        source = Path(generated.__file__).read_text(encoding="utf-8")
        calls = re.findall(r"^    (\w+) (\d+) (\d+) \S+ => ", (ROOT / "kindle-engine/src/calls.rs").read_text(), re.M)
        self.assertGreater(len(calls), 15)
        for name, service, method in calls:
            found = re.search(rf"def {name}_raw\(.*?_run_command\((\d+), (\d+)", source, re.S)
            self.assertEqual((service, method), found.groups(), name)

    def test_login_and_who_may_ask(self) -> None:
        self.add()
        self.start()
        self.assertEqual(self.call("/v1/decks")[1]["error"], "login_needed")
        self.assertEqual(self.login()[1]["error"], "ankiweb_empty")
        self.upload()
        self.assertEqual(self.login(password="wrong")[1]["error"], "login_failed")
        status, reply = self.login()
        self.assertEqual((status, [deck["name"] for deck in reply["decks"]]), (200, ["Exam"]))
        self.assertEqual(self.call("/v1/decks", token="x" * 20)[0], 401)
        kept = b"".join(file.read_bytes() for file in (self.dir / "kindle").rglob("*") if file.is_file())
        self.assertNotIn(b"secret", kept)
        self.start()
        self.assertEqual(self.call("/v1/decks")[1], reply)
        self.assertEqual(self.call("/v1/logout", {})[0], 200)
        self.assertEqual(self.call("/v1/decks")[1]["error"], "login_needed")

    def test_a_deck_as_the_add_on_gives_it(self) -> None:
        for fsrs in (False, True):
            self.col.set_config("fsrs", fsrs)
            sub = self.col.decks.id("Exam::Sub")
            for index in range(12):
                card_id = self.add(f"{fsrs} {index}", deck=sub if index % 3 else self.deck)
                if index % 2:
                    self.mature(card_id, index - 6, index + 1)
            config = self.col.decks.config_dict_for_deck_id(self.deck)
            config["new"]["delays"], config["new"]["perDay"] = [0.5, 15, 1440], 7
            config["newGatherPriority"] = 4 if fsrs else 0
            self.col.decks.update_config(config)
            self.col.sched.suspend_cards([self.add(f"{fsrs} suspended")])
            self.col.sched.bury_cards([self.add(f"{fsrs} buried")])
            self.upload()
            self.start(f"kindle-{fsrs}")
            self.assertEqual(self.login()[0], 200)
            for chosen in (self.deck, sub):
                self.col.set_config("applyAllParentLimits", chosen == sub)
                self.sync_desk()
                got, = self.sync(decks=[chosen])["decks"]
                engine = addon.Engine(self.col, addon.Ledger(self.dir / f"add-on {fsrs} {chosen}.db"))
                want, = engine.snapshot([chosen], 0, True)
                for deck in (got, want):
                    deck.pop("media")
                    for card in deck["cards"]:
                        card[1] = card[1].split("-")[0]  # each has its own converter
                self.assertEqual(got, json.loads(json.dumps(want)))

    def test_reviews_become_what_the_add_on_makes_of_them(self) -> None:
        for fsrs in (False, True):
            with self.subTest(fsrs=fsrs):
                self.col.set_config("fsrs", fsrs)
                cards = [self.add(f"{fsrs} {index}") for index in range(24)]
                for index, card_id in enumerate(cards[:16]):
                    self.mature(card_id, index % 5 - 4, 3 + index)
                self.upload()
                self.col.close()
                shutil.copy(self.dir / "desk.anki2", self.dir / f"twin {fsrs}.anki2")
                self.col.reopen()
                twin = addon.Engine(self.desk(f"twin {fsrs}"), addon.Ledger(self.dir / f"twin {fsrs}.db"))
                self.start(f"kindle-{fsrs}")
                self.login()
                reviews = []
                for index, card_id in enumerate(cards):
                    days = index % 4
                    reviews.append(self.review(card_id, 1 + index % 4, ago=days * DAY + 60))
                    if index % 3 == 0:
                        reviews.append(self.review(card_id, 3, ago=days * DAY + 30))
                reviews += [self.review(cards[5], action="suspend"), self.review(cards[5]), self.review(12345),
                            {"uid": "broken"}, self.review(cards[6], 9)]
                results = self.sync(*reviews)["results"]
                self.assertEqual(results, twin.apply_reviews(reviews))
                self.assertEqual({item["result"] for item in results}, {"applied", "missing", "suspended", "invalid"})
                self.sync_desk()
                got, want = self.rows(self.col), self.rows(twin.col)
                # The last review's id on this side; the time a card was moved differs.
                self.assertEqual(got, want)
                again = self.sync(*reviews)["results"]
                self.assertEqual({item["result"] for item in again}, {"duplicate", "missing", "suspended", "invalid"})

    def test_the_other_devices_come_first(self) -> None:
        card_id, other = self.add(), self.add("other")
        self.mature(card_id)
        self.upload()
        self.start()
        self.login()
        # Not in the same millisecond as the desk's: that would be one review.
        mine = self.review(card_id, ago=60)
        card = self.col.get_card(card_id)
        card.start_timer()
        self.col.sched.answerCard(card, 2)
        self.sync_desk()
        self.assertEqual(self.results(mine, self.review(other)), ["reviewed_elsewhere", "applied"])
        self.sync_desk()
        self.assertEqual(self.col.db.list("select ease from revlog where cid = ?", card_id), [2])
        self.assertEqual(self.col.db.list("select ease from revlog where cid = ?", other), [3])

    def test_reviews_wait_when_the_server_is_away(self) -> None:
        card_id = self.add()
        self.upload()
        self.start()
        self.login()
        self.server_process.kill()
        self.server_process.wait()
        status, reply = self.call("/v1/sync", {"protocol": 1, "reviews": [self.review(card_id)], "decks": [str(self.deck)]})
        self.assertEqual((status, reply["error"]), (503, "ankiweb_unreachable"))
        self.start_server()
        self.assertEqual(self.results(self.review(card_id)), ["applied"])

    def test_the_servers_collection_is_never_replaced(self) -> None:
        # The Kindle has entered reviews but could not send them on; meanwhile
        # the owner changes a note type, and only one collection can survive.
        card_id, late = self.add(), self.add("late")
        self.mature(late, -3)
        self.upload()
        self.start()
        self.login()
        first, second = self.review(card_id), self.review(late, ago=2 * DAY)
        self.sync(first)
        # As if the reviews after the first had never reached the server.
        self.stop()
        with sqlite3.connect(self.dir / "kindle" / "ledger.db") as ledger:
            for review in (first, second):
                ledger.execute("insert or replace into unsent values (?, ?)", (review["uid"], json.dumps(review)))
            ledger.execute("insert into reviews values (?, ?, ?, 'applied', 0)", (second["uid"], late, 1))
        ledger.close()
        model = self.col.models.by_name("Basic")
        self.col.models.add_field(model, self.col.models.new_field("Extra"))
        self.col.models.update_dict(model)
        self.sync_or_upload()
        self.start()
        third = self.review(card_id, base=int(first["at"]))
        self.assertEqual(self.results(third), ["applied"])
        self.sync_desk()
        self.assertEqual(len(self.col.models.by_name("Basic")["flds"]), 3)
        self.assertEqual(self.col.db.list("select id from revlog where cid = ?", late), [int(second["at"])])
        self.assertEqual(self.col.db.list("select ease from revlog where cid = ?", card_id), [3, 3])

    def change_a_note_type(self) -> None:
        self.sync_or_upload()
        model = self.col.models.by_name("Basic")
        self.col.models.add_field(model, self.col.models.new_field(f"Extra {time.time()}"))
        self.col.models.update_dict(model)
        self.upload()

    def ledger(self, query: str) -> list:
        ledger = sqlite3.connect(self.dir / "kindle" / "ledger.db")
        try:
            return ledger.execute(query).fetchall()
        finally:
            ledger.close()

    def test_no_review_is_lost_when_the_collection_is_replaced(self) -> None:
        # In every case the server gets another collection between the Kindle
        # fetching changes and sending its review.
        for case in ("at once", "after a broken exchange", "after a login", "with a refused sync", "stopped"):
            with self.subTest(case):
                card_id = self.add(case)
                self.upload()
                self.relay()
                self.start()
                self.assertEqual(self.login()[0], 200)
                self.meetings = 0
                review = self.review(card_id, ago=120)

                def meets(number: int) -> bool:
                    if number == 2 and case == "at once":
                        self.change_a_note_type()
                    return number == 2 and case != "at once"

                self.meets = meets
                reply = self.sync(review)
                self.assertEqual([item["result"] for item in reply["results"]], ["applied"])
                self.assertEqual(reply["ankiweb"], "ok" if case == "at once" else "failed")
                self.meets = lambda number: False
                if case != "at once":
                    self.change_a_note_type()
                if case == "after a login":
                    self.assertEqual(self.login()[0], 200)
                elif case == "with a refused sync":
                    status, answer = self.call("/v1/sync", {
                        "protocol": 1, "reviews": [self.review(99999, base=1)], "decks": ["99999"]})
                    self.assertEqual((status, answer["error"]), (409, "other_profile"))
                elif case == "stopped":
                    # The new collection had come, the note about it had not.
                    self.sync()
                    self.stop()
                    ledger = sqlite3.connect(self.dir / "kindle" / "ledger.db")
                    with ledger:
                        ledger.execute("update reviews set revlog = 5")
                        ledger.execute("insert into unsent values (?, ?)", (review["uid"], json.dumps(review)))
                        ledger.execute("insert into settings values ('replacing', '1')")
                    ledger.close()
                    self.start()
                self.assertEqual(self.sync()["ankiweb"], "ok")
                self.sync_or_upload()
                self.assertEqual(self.col.db.list("select id from revlog where cid = ?", card_id), [int(review["at"])])
                self.assertEqual(self.ledger("select * from unsent"), [])
                self.assertEqual(self.results(review), ["duplicate"])

    def test_unsent_reviews_keep_their_account(self) -> None:
        card_id = self.add()
        self.upload()
        yours = self.desk("yours")
        note = yours.new_note(yours.models.by_name("Basic"))
        note.fields = ["yours", "a"]
        yours.add_note(note, yours.decks.id("Yours"))
        mine = self.auth
        for user in ("you", "Me"):
            self.upload(yours, user)
        self.auth = mine
        self.relay()
        self.start()
        collection = self.login()[1]["collection"]
        self.meetings, self.meets = 0, lambda number: number == 2
        self.assertEqual(self.sync(self.review(card_id))["ankiweb"], "failed")
        self.assertEqual(self.login("you")[1]["error"], "unsent_reviews")
        self.meets = lambda number: False
        self.assertEqual(self.sync()["ankiweb"], "ok")
        self.sync_desk()
        self.assertEqual(self.col.db.scalar("select count(*) from revlog"), 1)
        # On a server of one's own these are two people.
        status, reply = self.login("Me")
        self.assertEqual((status, [deck["name"] for deck in reply["decks"]]), (200, ["Yours"]))
        self.assertNotEqual(reply["collection"], collection)

    def test_a_login_that_fails_leaves_nothing(self) -> None:
        self.add()
        self.upload()
        self.relay()
        self.start()
        self.meets = lambda number: True
        self.assertNotEqual(self.login()[0], 200)
        self.assertEqual(self.ledger("select * from settings"), [])
        self.assertEqual(self.call("/v1/decks")[1]["error"], "login_needed")
        # Stopped in the middle of it.
        self.meets = lambda number: False
        self.assertEqual(self.login()[0], 200)
        self.stop()
        ledger = sqlite3.connect(self.dir / "kindle" / "ledger.db")
        with ledger:
            ledger.execute("insert into settings values ('trying', '1')")
        ledger.close()
        self.start()
        self.assertEqual(self.call("/v1/decks")[1]["error"], "login_needed")

    def test_a_crash_in_a_late_review_is_put_right_first(self) -> None:
        card_id = self.add()
        self.mature(card_id, -7)
        self.upload()
        self.start()
        self.login()
        self.stop()
        # Stopped after Anki had the answer and before it was dated back.
        half = self.desk("kindle/collection")
        notes = addon.Ledger(self.dir / "scratch.db")
        engine = addon.Engine(half, notes)
        review = self.review(card_id, ago=7 * DAY)

        class Stop(BaseException):
            pass

        def stop(*_args) -> None:
            raise Stop

        engine._date_back = stop
        with self.assertRaises(Stop):
            engine.apply_reviews([review])
        (uid, card, change), = notes.started()
        notes.close()
        half.close()
        change.pop("device")
        ledger = sqlite3.connect(self.dir / "kindle" / "ledger.db")
        with ledger:
            ledger.execute("insert into started values (?, ?, ?)", (uid, card, json.dumps(change)))
        ledger.close()
        self.start()
        self.assertEqual(self.results(review), ["duplicate"])
        self.sync_desk()
        card = self.col.get_card(card_id)
        self.assertEqual(card.due - self.col.sched.today, card.ivl - 7)
        self.assertEqual(self.col.db.scalar("select count(*) from revlog"), 1)

    def test_a_replaced_picture_is_noticed(self) -> None:
        media = Path(self.col.media.dir())
        (media / "a.png").write_bytes(picture(12, 12))
        card_id, gone = self.add('<img src="a.png">'), self.add('x<img src="later.png">')
        self.upload()
        self.sync_desk(media=True)
        self.start()
        self.login()

        def stamp() -> str:
            return self.sync()["decks"][0]["media"]

        def width() -> int:
            cards = self.call("/v1/cards", {"cards": [str(card_id), str(gone)]})[1]["cards"]
            return cards[0]["front_images"][0]["width"]

        first = stamp()
        self.assertEqual(width(), 12)
        (media / "other.png").write_bytes(picture(9, 9))
        self.sync_desk(media=True)
        self.assertEqual(stamp(), first)  # none of a card that was asked for
        # The desktop's Anki looks only when the folder changed, and takes a
        # file for the same one while its time is the same whole second.
        (media / "a.png").unlink()
        (media / "a.png").write_bytes(picture(52, 12))
        os.utime(media / "a.png", (time.time() + 5, time.time() + 5))
        self.sync_desk(media=True)
        second = stamp()
        self.assertNotEqual(second, first)
        self.assertEqual(width(), 52)
        self.assertEqual(stamp(), second)
        (media / "later.png").write_bytes(picture(9, 9))
        self.sync_desk(media=True)
        self.assertNotEqual(stamp(), second)

    def test_another_protocol_changes_nothing(self) -> None:
        card_id = self.add()
        self.upload()
        self.start()
        self.login()
        for protocol in (999, None):
            status, reply = self.call("/v1/sync", {
                "protocol": protocol, "reviews": [self.review(card_id)], "decks": [str(self.deck)]})
            self.assertEqual((status, reply["error"]), (400, "protocol"))
        self.assertEqual(self.ledger("select * from reviews"), [])

    def sync_or_upload(self) -> None:
        # The desk had not seen the first review: fetch it before the change.
        reply = self.col.sync_collection(self.auth, False)
        if reply.required not in (reply.NO_CHANGES, reply.NORMAL_SYNC):
            self.upload()

    def test_another_account_starts_afresh(self) -> None:
        card_id = self.add()
        self.upload()
        self.start()
        self.login()
        self.sync(self.review(card_id))
        before = self.sync()["collection"]
        yours = self.desk("yours")
        note = yours.new_note(yours.models.by_name("Basic"))
        note.fields = ["yours", "a"]
        yours.add_note(note, yours.decks.id("Yours"))
        self.upload(yours, "you")
        status, reply = self.login("you")
        self.assertEqual((status, [deck["name"] for deck in reply["decks"]]), (200, ["Yours"]))
        self.assertNotEqual(reply["collection"], before)
        status, reply = self.call("/v1/sync", {"protocol": 1, "collection": before, "reviews": [self.review(card_id)]})
        self.assertEqual((status, reply["error"]), (409, "other_profile"))

    def test_texts_and_only_the_pictures_they_need(self) -> None:
        media = Path(self.col.media.dir())
        (media / "小 图.png").write_bytes(picture(320, 200))
        (media / "large.png").write_bytes(picture(2400, 1000))
        (media / "unused.png").write_bytes(picture(10, 10))
        (media / "broken.png").write_bytes(b"not a picture")
        cards = [
            self.add('图<img src="小 图.png">', "a"),
            self.add("big", '<img src="large.png">'),
            self.add('gone<img src="gone.png">', "a"),
            self.add('broken<img src="broken.png">', "a"),
            self.add("强度 f<sub>ck</sub><br>A. f<sub>y</sub><br>B. f<sub>cd</sub>", "B"),
            self.add(r"\(f_{ck} \geq 20\)，\(\hat{y}\)", r"\(\begin{array}{l}a\\b\end{array}\)"),
            self.add("{{c1::北京}} 是首都", "补充", model="Cloze"),
            self.add("", "no front"),
            self.add("sound", "x[sound:a.mp3]"),
            # As deep as the converter goes, deeper, and very long: QuickJS has
            # less room than Python and Node.
            self.add("\\(" + "\\sqrt{" * 28 + "x" + "}" * 28 + "\\)", "a"),
            self.add("\\(" + "\\sqrt" * 59 + " x\\)", "a"),
            self.add("\\(" + "\\sqrt" * 260 + " x\\)", "\\(" + "^" * 600 + "x\\)"),
            self.add("\\(" + "a+" * 4900 + "b\\)", "\\(" * 9000),
            self.add(r"面积？<br>A. \(\pi r\)<br>B. \(\pi r^2\)", r"\(A=\pi r^2\)"),
            self.add(r"面积 \(A={{c1::\frac{a}{b} }}\)", "", model="Cloze"),
        ]
        self.upload()
        self.sync_desk(media=True)
        self.start()
        self.login()
        self.sync()
        status, reply = self.call("/v1/cards", {"cards": [str(card) for card in cards] + ["1"]})
        self.assertEqual(status, 200, reply)
        got = {int(card.pop("id")): card for card in reply["cards"]}
        engine = addon.Engine(self.col, addon.Ledger(self.dir / "add-on.db"))
        want = {int(card.pop("id")): card for card in engine.cards(cards)}
        small, big = got[cards[0]]["front_images"][0], got[cards[1]]["back_images"][0]
        self.assertEqual((small["width"], small["height"], big["width"], big["height"]), (320, 200, 1200, 500))
        for deck in (got, want):
            for card in deck.values():
                for side in ("front_images", "back_images"):
                    for image in card.get(side, []):
                        image.update(name="", width=0, height=0)
        broken = want.pop(cards[3])  # the add-on shows a broken picture as such
        self.assertEqual((got.pop(cards[3]).get("images_missing"), broken["front"]), (True, "broken"))
        self.assertEqual(got, want)
        status, data = self.call("/v1/media/" + small["name"] if small["name"] else "/v1/media/x")
        self.assertEqual(status, 404)  # names were wiped above
        reply = self.call("/v1/cards", {"cards": [str(cards[0]), str(cards[1])]})[1]["cards"]
        for card, side in zip(reply, ("front_images", "back_images")):
            for _ in range(2):  # fetched anew once the plugin has it
                status, data = self.call("/v1/media/" + card[side][0]["name"])
                self.assertEqual((status, data[:4]), (200, b"\x89PNG"))
        names = [file.name for file in (self.dir / "kindle").rglob("*.png")]
        self.assertEqual(names, [])

    def test_the_study_day_is_that_of_the_owners_devices(self) -> None:
        self.add()
        self.assertGreater(self.col.sched.day_cutoff, 0)  # Anki notes its time zone when it looks at the day
        self.upload()
        self.start(TZ="UTC-11")
        self.login()
        self.assertEqual(self.sync()["day_end"], self.col.sched.day_cutoff)
        self.sync_desk()
        self.assertEqual(self.sync()["day_end"], self.col.sched.day_cutoff)

    @unittest.skipIf(LUA is None, "lua is not available")
    def test_the_plugin_syncs_by_itself(self) -> None:
        (Path(self.col.media.dir()) / "图.png").write_bytes(picture(32, 20))
        self.add('图<img src="图.png">', "a")
        due, new = self.add("due"), self.add("new")
        self.mature(due)
        self.upload()
        self.sync_desk(media=True)
        result = subprocess.run(
            [LUA, str(ROOT / "tests/lua_harness/run_anki_direct.lua"), str(self.dir / "lua"), BINARY, self.server,
             str(self.deck), str(free_port())],
            capture_output=True, text=True, timeout=45, cwd=str(ROOT))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("ALL OK", result.stdout)
        self.sync_desk()
        self.assertEqual(self.col.db.list("select ease from revlog where cid = ?", due), [3])
        self.assertEqual(self.col.db.list("select ease from revlog where cid = ?", new), [4])


if __name__ == "__main__":
    unittest.main()
