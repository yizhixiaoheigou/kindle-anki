# Kindle Anki sync add-on: cards out, reviews in.
# Copyright (c) 2026 yizhixiaoheigou. License: AGPL-3.0-or-later.
"""Everything that touches the Anki collection.

Uses only the ``anki`` package, no GUI, so tests can run it on a scratch
collection. Reviews are entered through Anki's own scheduler; this module
never computes an interval itself.
"""

from __future__ import annotations

import hashlib
import json
import math
from pathlib import Path
import re
import sqlite3
import sys
import threading
import time
from typing import Any, Iterable

from anki.collection import Collection
from anki.errors import NotFoundError
from anki.scheduler.v3 import CardAnswer

# The .apkg converter's card rules: bundled as vendor/ in the released add-on,
# read from tools/ in the source tree.
_HERE = Path(__file__).resolve().parent
_CONVERTER = _HERE / "vendor"
if not _CONVERTER.is_dir():
    _CONVERTER = _HERE.parents[1] / "tools"
if str(_CONVERTER) not in sys.path:
    sys.path.insert(0, str(_CONVERTER))
import kindle_anki_importer as converter  # noqa: E402

from . import wholedeck  # noqa: E402

MAX_CARDS_PER_DECK = 500
MAX_CARDS_PER_REQUEST = 200
MAX_AHEAD_DAYS = 7
DAY = 86400

QUEUE_SUSPENDED = -1
QUEUE_NEW = 0
QUEUE_LEARNING = 1  # due is an epoch second
QUEUE_REVIEW = 2  # due is a day number
QUEUE_DAY_LEARNING = 3  # due is a day number
QUEUE_SIBLING_BURIED = -2
# A buried card keeps its due but not its queue, so tell the two kinds of due
# apart the way Anki does: a day number is never this large.
FIRST_EPOCH_DUE = 1_000_000_000

RATINGS = {1: CardAnswer.AGAIN, 2: CardAnswer.HARD, 3: CardAnswer.GOOD, 4: CardAnswer.EASY}

_STYLE_OR_SCRIPT = re.compile(r"<\s*(style|script)\b.*?<\s*/\s*\1\s*>", re.IGNORECASE | re.DOTALL)
_AV_TAG = re.compile(r"\[anki:[^\]]*\]")
_TYPE_BOX = re.compile(r"\[\[type:([^\]]+)\]\]")
_ANSWER_RULE = re.compile(r"<\s*hr\b[^>]*\bid\s*=\s*[\"']?answer[\"']?[^>]*>", re.IGNORECASE)
DEFAULT_DECK = 1  # in every collection
_BIDI_MARKS = re.compile("[\u2066-\u2069\u200e\u200f]")


def _step_seconds(state: Any) -> int:
    """How long the learning step of a scheduling state lasts; 0 for none."""

    kind = state.normal.WhichOneof("kind") if state.WhichOneof("kind") == "normal" else None
    if kind == "learning":
        return state.normal.learning.scheduled_secs
    return state.normal.relearning.learning.scheduled_secs if kind == "relearning" else 0


class Ledger:
    """What each device review turned into, so a resend is never entered
    twice and our own entries are told apart from other devices' reviews."""

    def __init__(self, path: str | Path) -> None:
        self._lock = threading.Lock()
        self._db = sqlite3.connect(str(path), check_same_thread=False)
        with self._db:
            self._db.execute(
                "create table if not exists reviews ("
                "uid text primary key, card integer, revlog integer, result text, at integer, "
                "device text not null default '')"
            )
            if "device" not in [row[1] for row in self._db.execute("pragma table_info(reviews)")]:
                self._db.execute("alter table reviews add column device text not null default ''")
            self._db.execute("create index if not exists by_card on reviews (card)")
            # Late reviews being entered, to finish them after a crash.
            self._db.execute(
                "create table if not exists started (uid text primary key, card integer, change text)"
            )
            # The image files cards asked for, by the name the devices know them
            # under; no such name: not there. And when that last changed.
            self._db.execute("create table if not exists asked (name text primary key, safe text)")
            self._db.execute("create table if not exists settings (name text primary key, value text)")

    def result(self, uid: str) -> str | None:
        with self._lock:
            row = self._db.execute("select result from reviews where uid = ?", (uid,)).fetchone()
        return row[0] if row else None

    def revlog_ids(self, card_id: int, device: str) -> set[int]:
        with self._lock:
            return {
                row[0]
                for row in self._db.execute(
                    "select revlog from reviews where card = ? and device = ? and revlog is not null",
                    (card_id, device),
                )
            }

    def add(self, uid: str, card_id: int, revlog_id: int | None, result: str, device: str) -> None:
        with self._lock, self._db:
            self._db.execute(
                "insert or replace into reviews values (?, ?, ?, ?, ?, ?)",
                (uid, card_id, revlog_id, result, int(time.time()), device),
            )
            self._db.execute("delete from started where uid = ?", (uid,))

    def start(self, uid: str, card_id: int, change: dict[str, Any]) -> None:
        with self._lock, self._db:
            self._db.execute("insert or replace into started values (?, ?, ?)", (uid, card_id, json.dumps(change)))

    def started(self) -> list[tuple[str, int, dict[str, Any]]]:
        with self._lock:
            rows = self._db.execute("select uid, card, change from started order by rowid").fetchall()
        return [(uid, card_id, json.loads(change)) for uid, card_id, change in rows]

    def forget(self, uid: str) -> None:
        with self._lock, self._db:
            self._db.execute("delete from started where uid = ?", (uid,))

    def asked(self) -> list[tuple[str, str]]:
        with self._lock:
            return self._db.execute("select name, safe from asked").fetchall()

    def remember(self, name: str, safe: str) -> None:
        """A card is about to show this version of an image file."""

        with self._lock, self._db:
            before = self._db.execute("select safe from asked where name = ?", (name,)).fetchone()
            if before and before[0] == safe:
                return
            self._db.execute("insert or replace into asked values (?, ?)", (name, safe))
            if before:
                self._db.execute(
                    "insert or replace into settings values ('images_changed', ?)", (str(time.time_ns()),))

    def images_changed(self) -> str:
        with self._lock:
            row = self._db.execute("select value from settings where name = 'images_changed'").fetchone()
        return row[0] if row else "0"

    def close(self) -> None:
        with self._lock:
            self._db.close()


class PlainImages:
    """Image files as they are. The GUI passes a version that shrinks them."""

    def size(self, path: Path) -> tuple[int, int] | None:
        with path.open("rb") as file:
            return converter._image_dimensions(file.read(512 * 1024))

    def read(self, path: Path) -> bytes:
        return path.read_bytes()


class MediaCatalog:
    """Looks up a card's images in Anki's media folder on demand.

    The device gets an ASCII name that changes with the file, so it can cache
    images by name alone.
    """

    def __init__(self, folder: str | Path, images: Any, ledger: Ledger) -> None:
        self.folder = Path(folder)
        self.images = images
        self.ledger = ledger
        self.files: dict[str, Path] = {}
        self._known: dict[str, dict[str, Any] | None] = {}
        # Whether a card asked for an image that is not there (yet).
        self.missed = False

    def get(self, name: str) -> dict[str, Any] | None:
        if name not in self._known:
            self._known[name] = self._look_up(name)
            self.ledger.remember(name, (self._known[name] or {}).get("name", ""))
        if self._known[name] is None:
            self.missed = True
        return self._known[name]

    def forget(self) -> None:
        """Look at the files again: Anki fetches images after the cards."""
        self._known.clear()

    def stamp(self) -> str:
        """Changes when a file that a card asked for is another one now, so that
        devices ask for such cards again. New files elsewhere do not count."""

        for name, safe in self.ledger.asked():
            found = self._find(name)
            now = found[1] if found else ""
            if now != safe:
                self.ledger.remember(name, now)
        return self.ledger.images_changed()

    def _find(self, name: str) -> tuple[Path, str] | None:
        """The file and the name devices know this version of it under."""

        if not name or name in (".", "..") or "/" in name or "\\" in name:
            return None
        path = self.folder / name
        try:
            stat = path.stat()
            if not path.is_file():
                return None
        except (OSError, ValueError):
            return None
        digest = hashlib.sha1(
            f"{name}|{stat.st_mtime_ns}|{stat.st_size}".encode("utf-8")
        ).hexdigest()[:20]
        suffix = path.suffix.lower()
        return path, digest + (suffix if re.fullmatch(r"\.[a-z0-9]{1,5}", suffix) else "")

    def _look_up(self, name: str) -> dict[str, Any] | None:
        found = self._find(name)
        if found is None:
            return None
        path, safe = found
        try:
            width, height = self.images.size(path) or (600, 400)
        except (OSError, ValueError):
            return None
        self.files[safe] = path
        return {"name": safe, "width": max(1, width), "height": max(1, height)}


def _plain(raw_html: str) -> str:
    return converter._clean(raw_html) or ""


class Engine:
    def __init__(self, col: Collection, ledger: Ledger, images: Any = None) -> None:
        self.col = col
        self.ledger = ledger
        self.media = MediaCatalog(col.media.dir(), images or PlainImages(), ledger)
        self._models: dict[int, Any] = {}
        self._code = wholedeck.content_version([
            Path(__file__), *(_CONVERTER / f"{name}.py" for name in (
                "kindle_anki_importer", "kindle_apkg", "kindle_cards", "kindle_math"))
        ])

    # -- decks -------------------------------------------------------------

    def decks(self) -> list[dict[str, Any]]:
        """Normal decks with today's counts, parents before children."""

        result: list[dict[str, Any]] = []

        def walk(node: Any, prefix: str) -> None:
            for child in node.children:
                name = prefix + child.name
                if not child.filtered:
                    result.append({
                        "id": str(child.deck_id),
                        "name": name,
                        "new": child.new_count,
                        "learn": child.learn_count,
                        "review": child.review_count,
                        "total": child.total_including_children,
                    })
                walk(child, name + "::")

        walk(self.col.sched.deck_due_tree(), "")
        return [deck for deck in result if deck["total"] > 0]

    # -- reviews -----------------------------------------------------------

    def foreign(self, deck_ids: Iterable[int], reviews: Iterable[Any]) -> bool:
        """Whether the collection holds other cards than the ones the device
        got: it was emptied or replaced. Its reviews would all be "missing"
        and gone."""

        if not self.col.db.scalar("select 1 from cards limit 1"):
            return True
        known = {deck_id for deck_id in deck_ids if self.col.decks.get(deck_id, default=False)}
        if known - {DEFAULT_DECK}:
            return False
        entries = [entry for entry in reviews if isinstance(entry, dict)]
        if any(self.col.db.scalar("select 1 from cards where id = ?", _number(entry.get("card")) or 0)
               for entry in entries):
            return False
        # Every collection has the deck Default. A deleted card's reviews stay
        # in the history, so they tell whether it is the same collection.
        bases = [base for base in (_number(entry.get("base")) for entry in entries) if base]
        return not known or bool(bases) and not any(
            self.col.db.scalar("select 1 from revlog where id = ?", base) for base in bases
        )

    def apply_reviews(self, reviews: Iterable[dict[str, Any]], device: str = "") -> list[dict[str, str]]:
        """Enter device reviews, oldest first. Each gets one result:

        applied             entered in Anki
        duplicate           this review was already entered; one that was
                            refused gets the same result again
        reviewed_elsewhere  the card was reviewed on another device after the
                            device got it; Anki's state is kept, so one day's
                            study is not counted twice
        missing / suspended the card is gone or suspended in Anki
        invalid             unusable entry

        An entry with ``action`` "suspend" instead of a rating suspends the
        card, whatever other devices did with it.

        A review Anki fails on gets no result, so the device keeps it and
        sends it again; the others go in. Later reviews of that card wait
        with it, to keep their order.
        """

        entries = [entry for entry in reviews if isinstance(entry, dict)]
        entries.sort(key=lambda entry: _number(entry.get("at")) or 0)
        undo_step = None
        results = []
        late: dict[int, list[int]] = {}
        failed: set[int] = set()
        if entries:
            # On the first look of a day Anki brings back what was buried. Have
            # it do so now, not after today's reviews have buried cards.
            self.col.sched.deck_due_tree()
            self._finish_started(late)
        for entry in entries:
            uid = str(entry.get("uid") or "")
            if not uid:
                results.append({"uid": uid, "result": "invalid"})
                continue
            before = self.ledger.result(uid)
            if before is not None:
                results.append({"uid": uid, "result": "duplicate" if before == "applied" else before})
                continue
            try:
                card_id = int(entry["card"])
                suspend = entry.get("action") == "suspend"
                rating = None if suspend else RATINGS[int(entry["rating"])]
                base = int(entry.get("base") or 0)
                answered_ms = int(entry["at"])
            except (KeyError, TypeError, ValueError, OverflowError):
                results.append({"uid": uid, "result": "invalid"})
                continue
            if card_id in failed:
                continue
            took_ms = min(max(_number(entry.get("took")) or 0, 0), 600_000)
            if undo_step is None:
                undo_step = self.col.add_custom_undo_entry("Kindle Anki")
            try:
                if suspend:
                    result, revlog_id = self._suspend(card_id), None
                else:
                    result, revlog_id = self._apply_one(
                        uid, card_id, rating, base, answered_ms, took_ms, late, device
                    )
            except Exception as error:
                print(f"kindle_anki_sync: review of card {card_id} failed: {error!r}")
                failed.add(card_id)
                # After an error Anki forgets its undo steps.
                undo_step = None
                continue
            self.ledger.add(uid, card_id, revlog_id, result, device)
            # Merged after every review: Anki keeps few undo steps.
            self.col.merge_undo_entries(undo_step)
            results.append({"uid": uid, "result": result})
        self._give_back(late)  # last, because this cannot be undone in Anki
        return results

    def _give_back(self, late: dict[int, list[int]]) -> None:
        """Anki counted late reviews against today's limits; they belong to
        their own day."""

        for deck_id, (new, review) in late.items():
            self.col._backend.extend_limits(deck_id=deck_id, new_delta=new, review_delta=review)

    def _suspend(self, card_id: int) -> str:
        try:
            self.col.get_card(card_id)
        except NotFoundError:
            return "missing"
        self.col.sched.suspend_cards([card_id])
        return "applied"

    def _apply_one(
        self, uid: str, card_id: int, rating: Any, base: int, answered_ms: int, took_ms: int,
        late: dict[int, list[int]], device: str,
    ) -> tuple[str, int | None]:
        col = self.col
        try:
            card = col.get_card(card_id)
        except NotFoundError:
            return "missing", None
        # ease 0 marks manual rescheduling, which is not a review.
        since = col.db.list(
            "select id from revlog where cid = ? and id > ? and ease > 0", card_id, base
        )
        ours = self.ledger.revlog_ids(card_id, device)
        if answered_ms in since and answered_ms not in ours:
            # Entered just before a crash, ahead of the ledger.
            return "duplicate", answered_ms
        if any(revlog_id not in ours for revlog_id in since):
            return "reviewed_elsewhere", None
        if card.queue == QUEUE_SUSPENDED:
            return "suspended", None

        now = time.time()
        answered = answered_ms / 1000
        # A wrong Kindle clock: not in the future, not before the last review.
        if answered > now or answered_ms <= max([base, *since]):
            answered = now
            answered_ms = int(now * 1000)
        late_days = self._days_ago(answered)
        # Anki schedules from today. For a review done on an earlier day, move
        # the card forward by that many days, answer it, and move it back, so
        # both the interval and the due date are those of the real day.
        shift = late_days if not card.odid else 0
        was_new = card.queue == QUEUE_NEW
        was_review = card.queue in (QUEUE_REVIEW, QUEUE_DAY_LEARNING)
        original_due, original_seen = card.due, card.last_review_time
        change = {
            "at": answered_ms, "device": device,
            # The study day of the answer, by Anki's count, and when it ended.
            "day": col.sched.today - late_days, "end": col.sched.day_cutoff - late_days * DAY,
            "shift": shift, "due": original_due, "seen": original_seen,
            "siblings": sorted(self._siblings(card, buried=False)) if late_days else [],
            "late": [card.odid or card.did, int(was_new), int(was_review)] if late_days else None,
        }
        if shift and not was_new:
            if card.type != 0 and card.due < FIRST_EPOCH_DUE:
                card.due += shift
            # A card last answered in an older Anki does not carry the time,
            # and FSRS would count the days from its history up to today.
            seen = original_seen or (max(base, *since, 0) // 1000)
            if seen:
                card.last_review_time = min(int(now), seen + shift * DAY)
        if shift:
            # Anki saves the moved card, the answer and the correction one by
            # one. After a crash in between, this says what is left to do.
            self.ledger.start(uid, card_id, {**change, "moved": card.due})
        # Always, even with nothing to move: it makes Anki drop the study queue
        # it has prepared. While it holds one, it takes an answer only for the
        # card at its top.
        col.update_card(card)
        try:
            card.start_timer()
            states = col._backend.get_scheduling_states(card_id)
            answer = col.sched.build_answer(card=card, states=states, rating=rating)
            step = _step_seconds(answer.new_state)
            answer.answered_at_millis = answered_ms
            answer.milliseconds_taken = took_ms
            col.sched.answer_card(answer)
        except Exception:
            if shift and not was_new:
                card = col.get_card(card_id)
                card.due = original_due
                card.last_review_time = original_seen
                col.update_card(card)
            if shift:
                self.ledger.forget(uid)
            raise
        revlog_id = col.db.scalar("select max(id) from revlog where cid = ?", card_id)
        self._date_back(card_id, change, step, late)
        return "applied", revlog_id

    def _date_back(self, card_id: int, change: dict[str, Any], step: int, late: dict[int, list[int]]) -> None:
        """Anki has counted from now; count from when the card was answered.
        Sets fixed dates, so that doing it twice does no harm. ``step``: the
        seconds of the learning step the answer led to, else 0."""

        col, answered = self.col, change["at"] / 1000
        card = col.get_card(card_id)
        queue, due = card.queue, card.due
        if queue in (QUEUE_LEARNING, QUEUE_DAY_LEARNING) and step:
            # Whether a step ends on the same study day depends on the time of
            # the answer, too, not on that of the sync.
            back = answered + step
            if back < change["end"]:
                queue, due = QUEUE_LEARNING, int(back)
            else:
                queue, due = QUEUE_DAY_LEARNING, change["day"] + int((back - change["end"]) // DAY) + 1
        elif queue == QUEUE_REVIEW and change["shift"]:
            due = change["day"] + card.ivl
        if (queue, due) != (card.queue, card.due):
            card.queue, card.due = queue, due
            col.update_card(card)
        if change["siblings"]:
            # Answering buried the note's other cards for today. That belonged
            # to the day of the review and has passed.
            hidden = set(change["siblings"]) & self._siblings(card, buried=True)
            if hidden:
                col.sched.unbury_cards(sorted(hidden))
        if change["late"]:
            deck_id, new, review = change["late"]
            counts = late.setdefault(deck_id, [0, 0])
            counts[0] += new
            counts[1] += review

    def finish_interrupted(self) -> None:
        """Put right what a crash left half done, before Anki sends it on."""

        if self.ledger.started():
            self.col.sched.deck_due_tree()
            late: dict[int, list[int]] = {}
            self._finish_started(late)
            self._give_back(late)

    def _finish_started(self, late: dict[int, list[int]]) -> None:
        """Late reviews that a crash interrupted."""

        for uid, card_id, change in self.ledger.started():
            try:
                card = self.col.get_card(card_id)
            except NotFoundError:
                self.ledger.forget(uid)
                continue
            last = self.col.db.first(
                "select id, ivl from revlog where cid = ? and ease > 0 order by id desc limit 1", card_id
            )
            if last and last[0] == change["at"]:
                # Anki has the answer, dated from the day of the crash.
                interval = last[1]
                self._date_back(card_id, change, -interval if interval < 0 else interval * DAY, late)
                self.ledger.add(uid, card_id, change["at"], "applied", change["device"])
                continue
            if not (last and last[0] > change["at"]) and card.due == change["moved"]:
                card.due, card.last_review_time = change["due"], change["seen"]
                self.col.update_card(card)
            self.ledger.forget(uid)

    def _siblings(self, card: Any, buried: bool) -> set[int]:
        return set(self.col.db.list(
            f"select id from cards where nid = ? and id != ? and queue {'=' if buried else '!='} ?",
            card.nid, card.id, QUEUE_SIBLING_BURIED,
        ))

    def _days_ago(self, when: float) -> int:
        day_start = self.col.sched.day_cutoff - DAY
        return max(0, math.ceil((day_start - when) / DAY))

    # -- cards -------------------------------------------------------------

    def snapshot(
        self, deck_ids: Iterable[int], ahead_days: int = 0, full: bool = False
    ) -> list[dict[str, Any]]:
        """The chosen decks. ``full`` gives the schedule of every card, for a
        device that schedules by itself and asks for the texts separately.
        Otherwise the cards to study today, plus those coming up in
        ``ahead_days``."""

        ahead_days = min(max(ahead_days, 0), MAX_AHEAD_DAYS)
        self._load_models()
        wanted = []
        for deck_id in dict.fromkeys(deck_ids):
            deck = self.col.decks.get(deck_id, default=False)
            if deck and not deck.get("dyn"):
                wanted.append(deck_id)
        # A chosen parent already includes its subdecks.
        covered = {
            child for deck_id in wanted for child in self.col.decks.deck_and_child_ids(deck_id)
            if child != deck_id
        }
        if full:
            return [
                {
                    "id": str(deck_id), "name": self.col.decks.name(deck_id), "all": True,
                    "media": self.media.stamp(), **wholedeck.snapshot(self.col, deck_id, self._code),
                }
                for deck_id in wanted if deck_id not in covered
            ]
        seen: set[int] = set()
        return [
            self._deck_snapshot(deck_id, ahead_days, seen)
            for deck_id in wanted if deck_id not in covered
        ]

    def _load_models(self) -> None:
        self.media.forget()
        self._models, _ = converter._models(
            json.dumps({str(model["id"]): model for model in self.col.models.all()})
        )

    def cards(self, card_ids: Iterable[int]) -> list[dict[str, Any]]:
        """The texts of these cards, for a device that has their schedule.
        Cards deleted meanwhile are left out. ``images_missing`` tells it to
        ask again once the media folder has changed."""

        self._load_models()
        result = []
        for card_id in list(dict.fromkeys(card_ids))[:MAX_CARDS_PER_REQUEST]:
            self.media.missed = False
            try:
                content = self._content(card_id)
            except NotFoundError:
                continue
            item = {"id": str(card_id), **({"skip": content} if isinstance(content, str) else content)}
            if self.media.missed:
                item["images_missing"] = True
            result.append(item)
        return result

    def _deck_snapshot(self, deck_id: int, ahead_days: int, seen: set[int]) -> dict[str, Any]:
        col = self.col
        today = col.sched.today
        previous = col.decks.get_current_id()
        col.decks.set_current(deck_id)
        try:
            queued = col.sched.get_queued_cards(fetch_limit=MAX_CARDS_PER_DECK).cards
        finally:
            col.decks.set_current(previous)
        plan: list[tuple[int, int, int, Any]] = [
            (item.card.id, 0, 0, item.states) for item in queued
        ]
        marks = ",".join(str(int(did)) for did in col.decks.deck_and_child_ids(deck_id))
        planned = {item[0] for item in plan}
        for card_id, due in col.db.all(
            f"select id, due from cards where did in ({marks}) and queue = {QUEUE_LEARNING}"
            " and due < ? order by due", col.sched.day_cutoff
        ):
            if card_id not in planned:
                plan.append((card_id, 0, due, None))
        if ahead_days:
            for card_id, due in col.db.all(
                f"select id, due from cards where did in ({marks})"
                f" and queue in ({QUEUE_REVIEW}, {QUEUE_DAY_LEARNING})"
                " and due > ? and due <= ? order by due, id", today, today + ahead_days
            ):
                plan.append((card_id, due - today, 0, None))
            per_day = int(col.decks.config_dict_for_deck_id(deck_id)["new"]["perDay"])
            upcoming = [
                card_id for card_id in col.db.list(
                    f"select id from cards where did in ({marks}) and queue = {QUEUE_NEW}"
                    " order by due, id limit ?", len(planned) + per_day * ahead_days
                ) if card_id not in planned
            ][: per_day * ahead_days]
            plan.extend(
                (card_id, 1 + index // per_day, 0, None) for index, card_id in enumerate(upcoming)
            )

        cards: list[dict[str, Any]] = []
        skipped: dict[str, int] = {}
        for card_id, day, due_at, states in plan:
            if card_id in seen or len(cards) >= MAX_CARDS_PER_DECK:
                continue
            seen.add(card_id)
            content = self._content(card_id)
            if isinstance(content, str):
                skipped[content] = skipped.get(content, 0) + 1
                continue
            states = states or col._backend.get_scheduling_states(card_id)
            cards.append({
                "id": str(card_id),
                **content,
                "base": str(col.db.scalar("select max(id) from revlog where cid = ?", card_id) or 0),
                "day": day,
                "due_at": due_at,
                "buttons": self._buttons(states, with_labels=day == 0),
            })
        return {
            "id": str(deck_id),
            "name": col.decks.name(deck_id),
            "cards": cards,
            "skipped": skipped,
        }

    def _buttons(self, states: Any, with_labels: bool) -> list[dict[str, Any]]:
        """Again/Hard/Good/Easy: seconds until the card returns, and Anki's
        own label. An early look at a later day has no exact label yet."""

        labels = self.col.sched.describe_next_states(states) if with_labels else [""] * 4
        buttons = []
        for state, label in zip((states.again, states.hard, states.good, states.easy), labels):
            buttons.append({"secs": _state_seconds(state), "label": _BIDI_MARKS.sub("", label)})
        return buttons

    def _content(self, card_id: int) -> dict[str, Any] | str:
        """Card text and images in the pack format's card shape, or why the
        card cannot be shown on a small screen."""

        card = self.col.get_card(card_id)
        note = card.note()
        model = self._models.get(card.note_type()["id"])
        reason = None
        # Choice notes keep their tappable options and clozes their marks;
        # everything else is what the user's own template shows.
        if model is not None and model.kind in ("choice", "cloze"):
            converted = converter.convert_card(model, list(note.fields), card.ord, self.media)
            if not isinstance(converted, str):
                return converted[0]
            reason = converted
            if reason == "image_occlusion":
                return reason
        rendered = self._rendered(card, note)
        if not isinstance(rendered, str):
            return rendered
        if model is not None and reason is None:
            converted = converter.convert_card(model, list(note.fields), card.ord, self.media)
            if not isinstance(converted, str):
                return converted[0]
        return reason or rendered

    def _rendered(self, card: Any, note: Any) -> dict[str, Any] | str:
        question = _STYLE_OR_SCRIPT.sub("", card.question())
        answer = _STYLE_OR_SCRIPT.sub("", card.answer())
        rule = _ANSWER_RULE.search(answer)
        if rule:
            answer = answer[rule.end():]
        elif answer.startswith(question):
            answer = answer[len(question):]
        typed = _TYPE_BOX.search(question)
        question = _AV_TAG.sub(" ", _TYPE_BOX.sub("", question))
        answer = _AV_TAG.sub(" ", _TYPE_BOX.sub("", answer))
        front, back = _plain(question), _plain(answer)
        front_images = converter._image_refs(question, self.media)
        back_images = converter._image_refs(answer, self.media)
        expected = ""
        if typed and typed.group(1) in note:
            expected = _plain(note[typed.group(1)])
            back = back or expected
        if not front and not front_images:
            return "empty_front"
        if not back and not back_images:
            return "empty_back"
        fields: dict[str, Any] = {"type": "short_answer", "front": front, "back": back}
        embedded = converter._embedded_choice(front, back, [question], [answer])
        if embedded:
            text, options, correct = embedded
            fields = {
                "type": "choice",
                "mode": "multiple" if len(correct) > 1 else "single",
                "front": text,
                "back": back,
                "options": options,
                "correct_indices": correct,
            }
        elif expected:
            fields["expected_answers"] = [expected]
        if front_images:
            fields["front_images"] = front_images
        if back_images:
            fields["back_images"] = back_images
        converter._add_marks(fields, [question], [answer], front if embedded else "")
        return fields

    def media_bytes(self, name: str) -> bytes | None:
        """An image named in the last snapshot; nothing else is readable."""
        path = self.media.files.get(name)
        if path is None:
            return None
        try:
            return self.media.images.read(path)
        except OSError:
            return None


def _number(value: Any) -> int | None:
    """A whole number, also as text: small JSON encoders lose long ones."""
    if isinstance(value, bool) or not isinstance(value, (int, float, str)):
        return None
    try:
        return int(value)
    except (ValueError, OverflowError):
        return None


def _state_seconds(state: Any) -> int:
    kind = state.WhichOneof("kind")
    if kind == "filtered":
        filtered = state.filtered
        if filtered.WhichOneof("kind") == "preview":
            return int(filtered.preview.scheduled_secs)
        normal = filtered.rescheduling.original_state
    else:
        normal = state.normal
    name = normal.WhichOneof("kind")
    if name == "learning":
        return int(normal.learning.scheduled_secs)
    if name == "relearning":
        return int(normal.relearning.learning.scheduled_secs)
    if name == "review":
        return int(normal.review.scheduled_days) * DAY
    return 0
