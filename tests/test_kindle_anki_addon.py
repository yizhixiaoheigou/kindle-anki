#!/usr/bin/env python3
"""The Anki sync add-on's core on scratch collections, with the real ``anki``
library. Skips without it; KINDLE_ANKI_REQUIRE_ANKI=1 makes that a failure.

    uv venv ~/.cache/kindle-anki-dev/core && uv pip install --python ... anki
"""

from __future__ import annotations

import errno
import json
import os
from pathlib import Path
import shutil
import socket
import struct
import sqlite3
import subprocess
import sys
import tempfile
import time
import types
import unittest
from unittest import mock
import urllib.error
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "tools"), str(ROOT / "anki-addon")]

try:
    from anki.collection import Collection
    from anki.cards import FSRSMemoryState  # only works after the line above
except ImportError:
    Collection = None
REQUIRE_ANKI = os.environ.get("KINDLE_ANKI_REQUIRE_ANKI") == "1"
if Collection is not None:
    from kindle_anki_sync import engine as addon
    from kindle_anki_sync.server import Devices, ServiceError, SyncServer
    from kindle_anki_sync.service import Service

LUA = shutil.which("lua") or shutil.which("luajit")
NODE = shutil.which("node")
DAY = 86400
PNG = b"\x89PNG\r\n\x1a\n" + b"\0\0\0\rIHDR" + struct.pack(">II", 320, 200) + b"\x08\x02\0\0\0"


def ms(seconds_ago: float = 0) -> int:
    return int((time.time() - seconds_ago) * 1000)


@unittest.skipIf(Collection is None and not REQUIRE_ANKI, "the anki package is not available")
class AddonTestCase(unittest.TestCase):
    def setUp(self) -> None:
        self.assertIsNotNone(Collection, "anki is required when KINDLE_ANKI_REQUIRE_ANKI=1")
        self.dir = Path(tempfile.mkdtemp(prefix="kindle-anki-addon-"))
        self.addCleanup(shutil.rmtree, self.dir, True)
        self.engines = []
        self.engine = self.open("main")
        self.col = self.engine.col
        self.deck = self.col.decks.id("Exam")

    def open(self, name: str):
        engine = addon.Engine(
            Collection(str(self.dir / f"{name}.anki2")), addon.Ledger(self.dir / f"{name}.ledger")
        )
        self.addCleanup(engine.ledger.close)
        self.addCleanup(engine.col.close)
        return engine

    def add(self, front="q", back="a", model="Basic", deck=None, col=None) -> list[int]:
        col = col or self.col
        note = col.new_note(col.models.by_name(model))
        note.fields[0], note.fields[1] = front, back
        col.add_note(note, deck or self.deck)
        return [card.id for card in note.cards()]

    def mature(self, card_id: int, due: int = 0, ivl: int = 10, col=None) -> None:
        """A review card due ``due`` days from today, seen ``ivl`` days before that."""
        col = col or self.col
        card = col.get_card(card_id)
        card.type = card.queue = 2
        card.ivl, card.factor, card.reps, card.due = ivl, 2500, 5, col.sched.today + due
        card.last_review_time = int(time.time()) + (due - ivl) * DAY
        col.update_card(card)

    def review(self, card_id: int, rating=3, ago: float = 5, base=0, uid=None, **extra) -> dict:
        return {"uid": uid or os.urandom(6).hex(), "card": str(card_id), "rating": rating,
                "at": ms(ago), "took": 4000, "base": str(base), **extra}

    def apply(self, *reviews, engine=None) -> list[str]:
        return [item["result"] for item in (engine or self.engine).apply_reviews(reviews)]


class ReviewTests(AddonTestCase):
    def test_review_is_entered_with_its_own_time_and_only_once(self) -> None:
        card_id, = self.add()
        self.mature(card_id)
        review = self.review(card_id, ago=3600)
        self.assertEqual(self.apply(review), ["applied"])
        after = self.col.get_card(card_id)
        self.assertGreater(after.ivl, 10)
        # An hour ago is still yesterday for Anki between 4 and 5 in the morning.
        yesterday = review["at"] / 1000 < self.col.sched.day_cutoff - DAY
        self.assertEqual(after.due, self.col.sched.today - yesterday + after.ivl)
        self.assertEqual(self.col.db.all("select id, ease, time from revlog"), [[review["at"], 3, 4000]])
        self.assertEqual(self.apply(review), ["duplicate"])
        self.assertEqual(self.col.db.scalar("select count() from revlog"), 1)

    def test_resend_after_a_crash_before_the_ledger_was_written(self) -> None:
        card_id, = self.add()
        self.mature(card_id)
        review = self.review(card_id)
        self.apply(review)
        self.engine.ledger._db.execute("delete from reviews")
        self.assertEqual(self.apply(review), ["duplicate"])

    def test_late_review_schedules_like_the_day_it_was_done(self) -> None:
        for fsrs in (False, True):
            for rating in (1, 2, 3, 4):
                with self.subTest(fsrs=fsrs, rating=rating):
                    name = f"late-{fsrs}-{rating}"
                    source = self.open(name)
                    if fsrs:
                        source.col.set_config("fsrs", True)
                    card_id, = self.add(col=source.col, deck=source.col.decks.id("D"))
                    self.mature(card_id, col=source.col)
                    source.col.close()
                    shutil.copy(self.dir / f"{name}.anki2", self.dir / f"{name}-late.anki2")
                    source.col.reopen()
                    late = self.open(name + "-late")
                    # The same history, two days further back.
                    self.mature(card_id, due=-2, col=late.col)
                    self.assertEqual(self.apply(self.review(card_id, rating), engine=source), ["applied"])
                    self.assertEqual(
                        self.apply(self.review(card_id, rating, ago=2 * DAY), engine=late), ["applied"])
                    on_time, delayed = source.col.get_card(card_id), late.col.get_card(card_id)
                    self.assertEqual(delayed.ivl, on_time.ivl)
                    self.assertEqual(delayed.queue, on_time.queue)
                    step = 2 * DAY if on_time.queue == 1 else 2
                    self.assertAlmostEqual(delayed.due, on_time.due - step, delta=6 if step > 2 else 0)
                    if fsrs:
                        self.assertAlmostEqual(
                            delayed.memory_state.stability, on_time.memory_state.stability, places=2)

    def test_late_fsrs_reviews_count_the_days_of_their_time(self) -> None:
        # Two cards alike; one last answered by a program that does not note
        # the time on the card, as Anki before 25.07.5.
        self.col.set_config("fsrs", True)
        noted, plain = self.add("noted")[0], self.add("plain")[0]
        for card_id in (noted, plain):
            for ago in (3.1, 3.09):
                self.assertEqual(self.apply(self.review(card_id, ago=ago * DAY)), ["applied"])
        self.col.db.execute("update cards set data = json_remove(data, '$.lrt') where id = ?", plain)
        for card_id in (noted, plain):
            base = self.col.db.scalar("select max(id) from revlog where cid = ?", card_id)
            self.assertEqual(self.apply(self.review(card_id, ago=1.05 * DAY, base=base)), ["applied"])
        first, second = self.col.get_card(noted).memory_state, self.col.get_card(plain).memory_state
        self.assertAlmostEqual(first.stability, second.stability, delta=0.01)

    def crash(self, review: dict, before: str | None) -> None:
        """Anki ends while a review is entered: before that call of the
        collection, or right after the answer."""

        class Crash(BaseException):
            pass

        def stop(*_args, **_kwargs):
            raise Crash

        def answered(*args, **kwargs):
            answer(*args, **kwargs)
            raise Crash

        answer = self.col.sched.answer_card
        self.col.sched.answer_card = stop if before else answered
        try:
            with self.assertRaises(Crash):
                self.apply(review)
        finally:
            self.col.sched.answer_card = answer

    def test_a_crash_in_the_middle_of_a_late_review(self) -> None:
        for before in ("answer", None):
            with self.subTest(before=before):
                card_id, = self.add(str(before))
                self.mature(card_id, due=-7, ivl=10)
                review = self.review(card_id, ago=7 * DAY)
                self.crash(review, before)
                self.assertEqual(self.apply(review), ["applied" if before else "duplicate"])
                card = self.col.get_card(card_id)
                self.assertTrue(21 <= card.ivl <= 29, card.ivl)
                self.assertEqual(card.due, self.col.sched.today - 7 + card.ivl)
                self.assertEqual(self.col.db.scalar("select count() from revlog where cid = ?", card_id), 1)
                self.assertEqual(self.engine.ledger.started(), [])
                self.assertEqual(self.apply(review), ["duplicate"])

    def test_a_refused_review_stays_refused_when_sent_again(self) -> None:
        card_id, = self.add()
        self.mature(card_id)
        self.assertEqual(self.apply(self.review(card_id, ago=50)), ["applied"])
        late = self.review(card_id, ago=20)
        for _ in range(2):
            result = self.engine.apply_reviews([late], "another device")
            self.assertEqual(result[0]["result"], "reviewed_elsewhere")

    def test_a_learning_step_ends_on_the_day_of_the_answer(self) -> None:
        # The steps are 1 and 10 minutes. Whatever the time of this test, the
        # study day ends when the test says so.
        cutoff = self.col.sched.day_cutoff
        for ago, end, queue in ((1800, 900, 1), (1800, -1500, 3), (5, 300, 3), (5, 3600, 1)):
            with self.subTest(ago=ago, end=end):
                card_id, = self.add(f"{ago} {end}")
                review = self.review(card_id, 3, ago=ago)
                answered = int(review["at"]) / 1000
                change = {"at": int(review["at"]), "day": self.col.sched.today, "end": time.time() + end,
                          "shift": 0, "siblings": [], "late": None}
                self.assertEqual(self.apply(review), ["applied"])
                self.engine._date_back(card_id, change, 600, {})
                card = self.col.get_card(card_id)
                self.assertEqual(card.queue, queue)
                self.assertAlmostEqual(
                    card.due, answered + 600 if queue == 1 else self.col.sched.today + 1, delta=1)
        self.assertEqual(cutoff, self.col.sched.day_cutoff)

    def bury_siblings(self) -> None:
        config = self.col.decks.config_dict_for_deck_id(self.deck)
        config["new"]["bury"] = config["rev"]["bury"] = True
        self.col.decks.update_config(config)

    def test_late_review_of_a_card_buried_today(self) -> None:
        card_id, = self.add()
        self.mature(card_id, due=-10)
        self.col.sched.deck_due_tree()
        self.col.sched.bury_cards([card_id], manual=False)
        self.assertEqual(self.apply(self.review(card_id, ago=10 * DAY)), ["applied"])
        card = self.col.get_card(card_id)
        # 10 days times 2.5, and Anki's random spread. Counted as 10 days
        # overdue it would be 37.
        self.assertTrue(21 <= card.ivl <= 29, card.ivl)
        self.assertEqual(card.due, self.col.sched.today - 10 + card.ivl)

    def test_late_reviews_do_not_bury_today(self) -> None:
        self.bury_siblings()
        for ago, hidden in ((2 * DAY, False), (5, True)):
            one, two = self.add(f"q{ago}", model="Basic (and reversed card)")
            self.mature(one, due=-2)
            self.mature(two)
            self.assertEqual(self.apply(self.review(one, ago=ago)), ["applied"])
            self.assertEqual(self.col.get_card(two).queue, -2 if hidden else 2)

    def test_late_new_cards_do_not_use_up_todays_quota(self) -> None:
        cards = [self.add(f"q{i}")[0] for i in range(30)]
        self.assertEqual(self.engine.decks()[0]["new"], 20)
        reviews = [self.review(card_id, 4, ago=DAY + i) for i, card_id in enumerate(cards[:5])]
        self.assertEqual(set(self.apply(*reviews)), {"applied"})
        self.assertEqual(self.engine.decks()[0]["new"], 20)
        self.apply(self.review(cards[6], 4))
        self.assertEqual(self.engine.decks()[0]["new"], 19)

    def test_answers_need_not_follow_the_order_of_the_study_queue(self) -> None:
        cards = [self.add(f"q{index}")[0] for index in range(6)]
        for card_id in cards[:4]:
            self.mature(card_id)
        self.col.decks.select(self.deck)
        sent = [int(card["id"]) for card in self.engine.snapshot([self.deck])[0]["cards"]]
        reviews = [self.review(card_id, ago=20 - index) for index, card_id in enumerate(reversed(sent))]
        self.assertEqual(self.apply(*reviews), ["applied"] * len(sent))
        self.assertEqual(self.col.db.scalar("select count() from revlog"), len(sent))

    def test_a_card_the_reader_is_done_with_is_suspended(self) -> None:
        card_id, = self.add()
        self.mature(card_id)
        stop = self.review(card_id, ago=1, action="suspend")
        del stop["rating"]
        self.assertEqual(self.apply(self.review(card_id, ago=9), stop), ["applied", "applied"])
        self.assertEqual(self.col.get_card(card_id).queue, -1)
        self.assertEqual(self.col.db.scalar("select count() from revlog"), 1)
        self.col.undo()
        self.assertEqual(self.col.get_card(card_id).queue, 2)
        self.assertEqual(self.apply(stop, {**stop, "uid": "x", "card": "5"}), ["duplicate", "missing"])

    def test_of_two_devices_with_the_same_card_the_first_counts(self) -> None:
        card_id, = self.add()
        self.mature(card_id)
        results = [
            self.engine.apply_reviews([self.review(card_id, ago=ago)], device)[0]["result"]
            for device, ago in (("one", 30), ("two", 20), ("one", 10))
        ]
        self.assertEqual(results, ["applied", "reviewed_elsewhere", "applied"])

    def test_opens_a_ledger_from_before_devices_were_noted(self) -> None:
        path = self.dir / "old.ledger"
        old = sqlite3.connect(str(path))
        old.execute("create table reviews (uid text primary key, card integer, revlog integer, "
                    "result text, at integer)")
        old.execute("insert into reviews values ('a', 1, 2, 'applied', 3)")
        old.commit()
        old.close()
        ledger = addon.Ledger(path)
        self.addCleanup(ledger.close)
        self.assertEqual(ledger.result("a"), "applied")
        ledger.add("b", 1, 4, "applied", "one")
        self.assertEqual(ledger.revlog_ids(1, "one"), {4})

    def test_card_reviewed_elsewhere_counts_once(self) -> None:
        card_id, = self.add()
        self.mature(card_id)
        phone = self.col.get_card(card_id)
        phone.start_timer()
        self.col.sched.answerCard(phone, 3)
        kept = self.col.get_card(card_id)
        # The same millisecond would mean the same review.
        time.sleep(0.01)
        for ago in (3600, 0):
            self.assertEqual(self.apply(self.review(card_id, ago=ago)), ["reviewed_elsewhere"])
        after = self.col.get_card(card_id)
        self.assertEqual((after.ivl, after.due, after.reps), (kept.ivl, kept.due, kept.reps))
        self.assertEqual(self.col.db.scalar("select count() from revlog"), 1)

    def test_several_reviews_of_one_card_across_batches(self) -> None:
        card_id, = self.add()
        first = [self.review(card_id, 1, ago=900), self.review(card_id, 3, ago=600)]
        # Sent out of order; entered oldest first.
        self.assertEqual(self.apply(first[1], first[0]), ["applied", "applied"])
        self.assertEqual(self.col.db.list("select ease from revlog order by id"), [1, 3])
        # The reply was lost: all of it comes again with one more review.
        again = self.engine.apply_reviews([*first, self.review(card_id, 3, ago=5)])
        self.assertEqual([item["result"] for item in again], ["duplicate", "duplicate", "applied"])
        self.assertEqual(self.col.get_card(card_id).queue, 2)

    def test_unusable_reviews_change_nothing(self) -> None:
        card_id, other = self.add()[0], self.add()[0]
        self.col.sched.suspend_cards([other])
        self.assertEqual(self.apply(self.review(12345), self.review(other)), ["missing", "suspended"])
        self.assertEqual(self.apply(
            {"uid": "x"}, self.review(card_id, 9), self.review(card_id, at="soon"),
            {"card": str(card_id), "rating": 3, "at": ms()}, "junk"), ["invalid"] * 4)
        self.assertEqual(self.col.db.scalar("select count() from revlog"), 0)

    def test_kindle_clock_in_the_future_or_reset(self) -> None:
        cards = [self.add()[0], self.add()[0]]
        for card_id in cards:
            self.mature(card_id)
        base = ms(3600)
        self.col.db.execute("insert into revlog values (?,?,0,3,10,5,2500,1000,1)", base, cards[1])
        self.assertEqual(self.apply(
            self.review(cards[0], ago=-5 * DAY), self.review(cards[1], base=base, ago=400 * DAY)),
            ["applied", "applied"])
        for card_id in cards:
            card = self.col.get_card(card_id)
            self.assertEqual(card.due, self.col.sched.today + card.ivl)
            newest = self.col.db.scalar("select max(id) from revlog where cid=?", card_id)
            self.assertAlmostEqual(newest / 1000, time.time(), delta=5)

    def test_one_failing_review_does_not_block_the_others(self) -> None:
        bad, = self.add("bad")
        good, = self.add("good")
        for card_id in (bad, good):
            self.mature(card_id)
        due = self.col.get_card(bad).due
        real = self.col.sched.answer_card

        def answer(card_answer):
            if card_answer.card_id == bad:
                card_answer.card_id = 1  # An error inside Anki, which then forgets its undo steps.
            return real(card_answer)

        self.col.sched.answer_card = answer
        reviews = [self.review(bad, ago=2 * DAY, uid="b1"), self.review(good, ago=90, uid="g"),
                   self.review(bad, ago=60, uid="b2")]
        self.assertEqual(self.engine.apply_reviews(reviews), [{"uid": "g", "result": "applied"}])
        self.assertEqual(self.col.get_card(bad).due, due)
        # Sent again once Anki can take it: nothing was lost or doubled.
        self.col.sched.answer_card = real
        self.assertEqual(self.apply(*reviews), ["applied", "duplicate", "applied"])

    def test_a_batch_is_one_undo_step(self) -> None:
        cards = [self.add(f"q{i}")[0] for i in range(40)]
        self.assertEqual(set(self.apply(*(self.review(c, 3, ago=100 - i) for i, c in enumerate(cards)))),
                         {"applied"})
        self.col.undo()
        self.assertEqual(self.col.db.scalar("select count() from revlog"), 0)


class SnapshotTests(AddonTestCase):
    def cards(self, ahead=0, deck=None) -> list[dict]:
        decks = self.engine.snapshot([deck or self.deck], ahead)
        self.assertEqual(len(decks), 1)
        return decks[0]["cards"]

    def test_todays_queue_with_anki_buttons(self) -> None:
        new, due, later = self.add("new")[0], self.add("due")[0], self.add("later")[0]
        self.mature(due)
        self.mature(later, due=3)
        current = self.col.decks.get_current_id()
        cards = {card["id"]: card for card in self.cards()}
        self.assertEqual(self.col.decks.get_current_id(), current)
        self.assertEqual(set(cards), {str(new), str(due)})
        self.assertEqual([b["secs"] for b in cards[str(new)]["buttons"]][0], 60)
        self.assertGreater(cards[str(due)]["buttons"][2]["secs"], 10 * DAY)
        self.assertTrue(all(b["label"] and "\u2068" not in b["label"] for b in cards[str(due)]["buttons"]))
        ahead = {card["id"]: card["day"] for card in self.cards(ahead=3)}
        self.assertEqual(ahead, {str(new): 0, str(due): 0, str(later): 3})

    def test_upcoming_new_cards_follow_the_daily_limit(self) -> None:
        for index in range(50):
            self.add(f"q{index}")
        days = [card["day"] for card in self.cards(ahead=2)]
        self.assertEqual([days.count(day) for day in (0, 1, 2)], [20, 20, 10])

    def test_a_learning_card_due_later_today_is_included(self) -> None:
        card_id, = self.add()
        self.apply(self.review(card_id, 1))
        card = self.col.get_card(card_id)
        card.due = min(int(time.time()) + 7200, self.col.sched.day_cutoff - 1)
        self.col.update_card(card)
        self.assertEqual([(c["id"], c["due_at"]) for c in self.cards()], [(str(card_id), card.due)])

    def test_note_types(self) -> None:
        def field(name, front, back, model="Basic"):
            card_id = self.add(front, back, model)[0]
            return next(card for card in self.cards() if card["id"] == str(card_id))

        basic = field("basic", "<b>法国</b>首都", "巴黎<br>Paris")
        self.assertEqual((basic["type"], basic["front"], basic["back"]),
                         ("short_answer", "法国首都", "巴黎\nParis"))
        self.add("dog", "狗", "Basic (and reversed card)")
        self.assertIn(("狗", "dog"), [(c["front"], c["back"]) for c in self.cards()])
        typed = field("typed", "2+2", "4", "Basic (type in the answer)")
        self.assertEqual((typed["front"], typed["back"], typed["expected_answers"]), ("2+2", "4", ["4"]))
        cloze = field("cloze", "水的化学式是{{c1::H2O}}", "记住", "Cloze")
        self.assertEqual((cloze["front"], cloze["expected_answers"]), ("水的化学式是[...]", ["H2O"]))
        choice = field("choice", "选一个<br>A. 甲<br>B. 乙<br>C. 丙", "B 因为")
        self.assertEqual((choice["type"], choice["options"], choice["correct_indices"]),
                         ("choice", ["甲", "乙", "丙"], [1]))

    def test_choice_note_type_and_custom_template(self) -> None:
        models = self.col.models
        packed = models.new("单选题")
        for name in ("题目", "选项", "答案", "解析"):
            models.add_field(packed, models.new_field(name))
        template = models.new_template("Card 1")
        template["qfmt"], template["afmt"] = "{{题目}}<script>draw('{{选项}}')</script>", "{{解析}}"
        models.add_template(packed, template)
        models.add(packed)
        custom = models.new("Vocabulary")
        for name in ("Word", "Meaning", "Example"):
            models.add_field(custom, models.new_field(name))
        template = models.new_template("Card 1")
        template["qfmt"], template["afmt"] = "{{Word}}", "{{Meaning}}<br><i>{{Example}}</i>"
        models.add_template(custom, template)
        models.add(custom)
        for name, fields in (("单选题", ["1+1=?", "1||2||3", "2", "加法"]),
                             ("Vocabulary", ["lush", "茂盛的", "a lush forest"])):
            note = self.col.new_note(models.by_name(name))
            note.fields = fields
            self.col.add_note(note, self.deck)
        choice, word = self.cards()
        self.assertEqual((choice["type"], choice["front"], choice["options"], choice["correct_indices"]),
                         ("choice", "1+1=?", ["1", "2", "3"], [1]))
        self.assertEqual((word["front"], word["back"]), ("lush", "茂盛的\na lush forest"))

    def whole(self, deck=None) -> dict:
        snapshot, = self.engine.snapshot([deck or self.deck], 0, True)
        snapshot["by_id"] = {int(row[0]): dict(zip(snapshot["fields"], row)) for row in snapshot["cards"]}
        return snapshot

    def test_a_whole_deck_has_every_card_but_suspended_ones(self) -> None:
        sub = self.col.decks.id("Exam::Sub")
        new, due, far = self.add("new")[0], self.add("due", deck=sub)[0], self.add("far")[0]
        self.mature(due, -2, 10)
        self.mature(far, 300, 400)
        self.col.sched.suspend_cards(self.add("suspended"))
        buried, = self.add("buried")
        self.col.sched.bury_cards([buried])
        whole = self.whole()
        self.assertTrue(whole["all"])
        self.assertEqual(set(whole["by_id"]), {new, due, far, buried})
        cards = whole["by_id"]
        self.assertEqual([cards[item]["due"] for item in (new, due, far)], [0, -2, 300])
        self.assertEqual([cards[item]["held"] for item in (new, buried)], [0, 1])
        self.assertEqual([cards[item]["group"] for item in (new, due)], [0, 1])
        self.assertEqual([group["parent"] for group in whole["groups"]], [-1, 0])
        # With its parents' limits, a deck chosen by itself names them.
        self.col.set_config("applyAllParentLimits", True)
        child = self.whole(sub)["groups"]
        self.assertEqual([(group["deck"] == str(self.deck), group["above"], group["parent"]) for group in child],
                         [(False, False, 1), (True, True, -1)])

    def test_a_filtered_deck_inside_a_chosen_one(self) -> None:
        self.add("lent")
        filtered = self.col.sched.get_or_create_filtered_deck(0)
        filtered.name = "Exam::Filtered"
        filtered.config.search_terms[0].search = "deck:Exam"
        self.col.sched.add_or_update_filtered_deck(filtered)
        stays, = self.add("stays")
        whole = self.whole()
        self.assertEqual(set(whole["by_id"]), {stays})
        self.assertEqual(len(whole["groups"]), 1)

    def test_which_fsrs_rules_this_anki_follows(self) -> None:
        # Anki changed them once. If it does again, the Kindle has to as well.
        self.col.set_config("fsrs", True)
        card_id, = self.add()
        self.mature(card_id, 100, 100)
        card = self.col.get_card(card_id)
        card.memory_state = FSRSMemoryState(stability=95, difficulty=5)
        self.col.update_card(card)
        hard = self.col._backend.get_scheduling_states(card_id).hard.normal.review
        rules = self.whole()["groups"][0]
        self.assertEqual(rules["hard_weakens"], hard.memory_state.stability < 94)
        self.assertEqual(rules["keeps_interval"], hard.scheduled_days >= 100)

    def test_a_cards_version_changes_with_its_content_only(self) -> None:
        card_id, other = self.add("text")[0], self.add("other")[0]
        before = self.whole()["by_id"]
        self.apply(self.review(card_id))
        self.assertEqual(self.whole()["by_id"][card_id]["v"], before[card_id]["v"])
        note = self.col.get_card(card_id).note()
        note.fields[0] = "edited"
        self.col.update_note(note)
        self.col.db.execute("update notes set mod = mod + 1 where id = ?", note.id)
        after = self.whole()["by_id"]
        self.assertNotEqual(after[card_id]["v"], before[card_id]["v"])
        self.assertEqual(after[other]["v"], before[other]["v"])

    def test_texts_of_cards_and_images_that_come_later(self) -> None:
        text, picture, empty = self.add("q")[0], self.add('<img src="p.png">')[0], self.add("", "a")[0]
        stamp = self.whole()["media"]
        cards = {int(card["id"]): card for card in self.engine.cards([text, picture, empty, 5])}
        self.assertEqual(cards[text]["front"], "q")
        self.assertNotIn("images_missing", cards[text])
        self.assertIn("skip", cards[empty])
        self.assertTrue(cards[picture]["images_missing"])
        self.assertNotIn(5, cards)
        (Path(self.col.media.dir()) / "p.png").write_bytes(PNG)
        self.assertNotEqual(self.whole()["media"], stamp)
        found, = self.engine.cards([picture])
        self.assertNotIn("images_missing", found)
        self.assertEqual(self.engine.media_bytes(found["front_images"][0]["name"]), PNG)
        # A file no card asked for changes nothing; another picture under the
        # same name does.
        stamp = self.whole()["media"]
        (Path(self.col.media.dir()) / "other.png").write_bytes(PNG)
        self.assertEqual(self.whole()["media"], stamp)
        (Path(self.col.media.dir()) / "p.png").write_bytes(PNG + b"new")
        self.assertNotEqual(self.whole()["media"], stamp)
        self.engine.media.forget()
        again, = self.engine.cards([picture])
        self.assertNotEqual(again["front_images"][0]["name"], found["front_images"][0]["name"])

    def test_images_and_only_those_images_are_served(self) -> None:
        folder = Path(self.col.media.dir())
        (folder / "地图 1.png").write_bytes(PNG)
        (folder / "private.png").write_bytes(PNG)
        self.add('<img src="地图 1.png">', "a")
        image = self.cards()[0]["front_images"][0]
        self.assertEqual((image["width"], image["height"]), (320, 200))
        self.assertRegex(image["name"], r"^[0-9a-f]{20}\.png$")
        self.assertEqual(self.engine.media_bytes(image["name"]), PNG)
        for name in ("private.png", "地图 1.png", "../main.anki2"):
            self.assertIsNone(self.engine.media_bytes(name))

    def test_parent_covers_subdecks_and_unusable_cards_are_counted(self) -> None:
        child = self.col.decks.id("Exam::一章")
        self.add("in child", deck=child)
        self.add("[sound:a.mp3]", "a")
        decks = self.engine.snapshot([child, self.deck, 999])
        self.assertEqual([(d["name"], len(d["cards"]), d["skipped"]) for d in decks],
                         [("Exam", 1, {"empty_front": 1})])


class ServerTests(AddonTestCase):
    """What a device sees over HTTP, on a real collection."""

    def setUp(self) -> None:
        super().setUp()
        self.ankiweb = []
        self.web_state = "ok"

        def ankiweb(media):
            self.ankiweb.append((media, self.col.db.scalar("select count() from revlog")))
            return self.web_state

        self.profile = "User 1"
        self.devices = Devices(self.dir / "devices.json")
        service = Service(lambda task: task(self.engine), ankiweb, lambda: self.profile)
        self.server = SyncServer(service, self.devices, port=0, host="127.0.0.1")
        self.server.start()
        self.addCleanup(self.server.stop)

    def call(self, path, body=None, token=None, headers=None):
        request = urllib.request.Request(f"http://127.0.0.1:{self.server.port}{path}")
        if body is not None:
            request.data = json.dumps(body).encode()
            request.add_header("Content-Type", "application/json")
        if token:
            request.add_header("Authorization", "Bearer " + token)
        for key, value in (headers or {}).items():
            request.add_header(key, value)
        try:
            with urllib.request.urlopen(request, timeout=10) as reply:
                raw, status = reply.read(), reply.status
        except urllib.error.HTTPError as error:
            raw, status = error.read(), error.code
        try:
            return status, json.loads(raw)
        except ValueError:
            return status, raw

    def pair(self) -> str:
        return self.call("/v1/pair", {"code": self.devices.new_code(), "name": "Kindle"})[1]["token"]

    def test_pairing(self) -> None:
        self.assertEqual(self.call("/v1/pair", {"code": "000000"})[1]["error"], "pairing_closed")
        self.assertEqual(self.call("/v1/decks")[0], 401)
        code = self.devices.new_code()
        token = self.call("/v1/pair", {"code": code, "name": "Kindle"})[1]["token"]
        self.assertEqual(self.call("/v1/decks", token=token)[0], 200)
        self.assertEqual(self.call("/v1/pair", {"code": code})[1]["error"], "pairing_closed")
        stored = (self.dir / "devices.json").read_text()
        self.assertNotIn(token, stored)
        self.assertEqual((self.dir / "devices.json").stat().st_mode & 0o777, 0o600)
        self.assertTrue(Devices(self.dir / "devices.json").find(token))
        self.devices.remove(self.devices.list()[0][0])
        self.assertEqual(self.call("/v1/decks", token=token)[0], 401)

    def test_a_sync_is_remembered_for_the_device_that_did_it(self) -> None:
        first, second = self.pair(), self.pair()
        self.assertEqual([device.get("synced") for _key, device in self.devices.list()], [None, None])
        body = {"protocol": 1, "reviews": [], "decks": []}
        self.assertEqual(self.call("/v1/sync", body, second)[0], 200)
        self.assertEqual(self.call("/v1/sync", {"protocol": 99}, first)[0], 400)
        synced = {key: device.get("synced") for key, device in Devices(self.dir / "devices.json").list()}
        self.assertIsNone(synced[self.devices.find(first)])
        self.assertAlmostEqual(synced[self.devices.find(second)], time.time(), delta=30)

    def test_code_closes_after_five_wrong_tries(self) -> None:
        code = self.devices.new_code()
        wrong = "111111" if code != "111111" else "222222"
        for _ in range(5):
            self.assertEqual(self.call("/v1/pair", {"code": wrong})[1]["error"], "wrong_code")
        self.assertEqual(self.call("/v1/pair", {"code": code})[1]["error"], "pairing_closed")

    def test_sync_fetches_enters_sends_then_hands_out_cards(self) -> None:
        card_id, other = self.add()[0], self.add("next")[0]
        self.mature(card_id)
        token = self.pair()
        listing = self.call("/v1/decks", token=token)[1]
        self.assertEqual([(d["name"], d["review"], d["new"]) for d in listing["decks"]], [("Exam", 1, 1)])
        body = {"protocol": 1, "collection": listing["collection"], "decks": [str(self.deck)],
                "reviews": [self.review(card_id)]}
        status, reply = self.call("/v1/sync", body, token)
        self.assertEqual((status, reply["ankiweb"]), (200, "ok"))
        self.assertEqual(self.ankiweb, [(True, 0), (False, 1)])
        self.assertEqual(reply["results"], [{"uid": body["reviews"][0]["uid"], "result": "applied"}])
        self.assertEqual([c["id"] for c in reply["decks"][0]["cards"]], [str(other)])
        # Nothing to send on: one AnkiWeb sync is enough.
        self.call("/v1/sync", {**body, "reviews": []}, token)
        self.assertEqual(len(self.ankiweb), 3)
        self.web_state = "failed"
        self.assertEqual(self.call("/v1/sync", {**body, "reviews": []}, token)[1]["ankiweb"], "failed")

    @unittest.skipIf(LUA is None and not REQUIRE_ANKI, "lua is not available")
    def test_the_kindle_plugin_against_this_add_on(self) -> None:
        (Path(self.col.media.dir()) / "图 1.png").write_bytes(PNG)
        self.add('法国首都 "引号" \\ 反斜杠', "巴黎")
        picture, = self.add('图<img src="图 1.png">', "a")
        due, phone = self.add("due")[0], self.add("phone")[0]
        self.mature(due)
        self.mature(phone)
        state = {}

        def ankiweb(media):
            # Between the Kindle's two syncs, the phone reviews one card.
            if len(self.ankiweb) == 1:
                card = self.col.get_card(phone)
                card.start_timer()
                self.col.sched.answerCard(card, 2)
                state["phone"] = self.col.get_card(phone).due
            self.ankiweb.append(media)
            return "ok"

        self.server._http.service._ankiweb = ankiweb
        code = self.devices.new_code()
        result = subprocess.run(
            [LUA, str(ROOT / "tests/lua_harness/run_anki_sync.lua"), str(self.dir / "kindle"),
             f"127.0.0.1:{self.server.port}", code, str(self.deck)],
            capture_output=True, text=True, timeout=50, cwd=str(ROOT))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("ALL OK", result.stdout)
        self.assertEqual(self.col.db.list("select ease from revlog where cid=? order by id", picture), [1, 3])
        self.assertEqual(self.col.db.all("select ease, time from revlog where cid=?", due), [[3, 3000]])
        self.assertEqual(self.col.db.list("select ease from revlog where cid=?", phone), [2])
        self.assertEqual(self.col.get_card(phone).due, state["phone"])

    def test_whole_decks_on_the_kindle(self) -> None:
        folder = Path(self.col.media.dir())
        (folder / "图.png").write_bytes(PNG)
        (folder / "远.png").write_bytes(PNG)
        self.add('图<img src="图.png">', "a")
        new1, = self.add("new1")
        self.add("强度 f<sub>ck</sub><br>A. f<sub>y</sub><br>B. f<sub>cd</sub>", "B")
        new2, = self.add("new2")
        self.add("", "no front")
        due1, due2, soon = (self.add(name)[0] for name in ("due1", "due2", "soon"))
        far, = self.add("far", 'a<img src="远.png">')
        for card_id, due, ivl in ((due1, 0, 10), (due2, 0, 10), (soon, 2, 5), (far, 60, 90)):
            self.mature(card_id, due, ivl)
        config = self.col.decks.config_dict_for_deck_id(self.deck)
        config["new"]["perDay"] = 3
        self.col.decks.update_config(config)
        front = self.col.db.scalar("select nid from cards where id = ?", new2)

        def ankiweb(media):
            # Edited in Anki while the Kindle was offline: third sync.
            self.ankiweb.append(media)
            if len(self.ankiweb) == 3:
                note = self.col.get_note(front)
                note.fields[0] = "new2 edited"
                note.mod = 0
                self.col.update_note(note)
                self.col.db.execute("update notes set mod = mod + 1 where id = ?", front)
            return "ok"

        self.server._http.service._ankiweb = ankiweb
        result = subprocess.run(
            [LUA, str(ROOT / "tests/lua_harness/run_anki_whole.lua"), str(self.dir / "kindle"),
             f"127.0.0.1:{self.server.port}", self.devices.new_code(), str(self.deck), str(folder / "远.png")],
            capture_output=True, text=True, timeout=50, cwd=str(ROOT))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("ALL OK", result.stdout)
        self.assertEqual(self.col.db.list("select ease from revlog where cid = ?", due1), [3])
        self.assertEqual(self.col.db.list("select ease from revlog where cid = ?", due2), [1])
        self.assertEqual(self.col.db.list("select ease from revlog where cid = ?", new1), [3])

    def test_another_profile_never_swallows_reviews(self) -> None:
        token = self.pair()
        collection = self.call("/v1/decks", token=token)[1]["collection"]
        self.profile = "Someone else"
        status, reply = self.call("/v1/sync", {"protocol": 1, "collection": collection,
                                               "reviews": [self.review(1)], "decks": []}, token)
        self.assertEqual((status, reply["error"]), (409, "other_profile"))
        self.assertIsNone(self.engine.ledger.result("x"))

    def test_reviews_wait_while_anki_has_to_choose_a_side(self) -> None:
        # Choosing "Download" then would throw away what was just entered.
        card_id, = self.add()
        self.mature(card_id)
        service = Service(lambda task: task(self.engine), lambda media: "full_sync_needed", lambda: "me")
        with self.assertRaises(ServiceError) as caught:
            service.sync({"reviews": [self.review(card_id)], "decks": [str(self.deck)]})
        self.assertEqual((caught.exception.status, caught.exception.code), (409, "full_sync_needed"))
        self.assertEqual(self.col.db.scalar("select count() from revlog"), 0)

    def test_an_emptied_collection_never_swallows_reviews(self) -> None:
        token = self.pair()
        gone = {"protocol": 1, "reviews": [self.review(1, uid="x")], "decks": ["1766480000000"]}
        status, reply = self.call("/v1/sync", gone, token)
        self.assertEqual((status, reply["error"]), (409, "other_profile"))
        self.assertIsNone(self.engine.ledger.result("x"))
        # The owner chose other decks since: the card is simply gone.
        self.add("another")
        status, reply = self.call("/v1/sync", {**gone, "decks": [str(self.deck)]}, token)
        self.assertEqual(reply["results"], [{"uid": "x", "result": "missing"}])

    def test_the_deck_default_is_no_proof_of_the_same_collection(self) -> None:
        token = self.pair()
        card_id, = self.add(deck=1)
        self.apply(self.review(card_id, ago=60))
        base = self.col.db.scalar("select max(id) from revlog")
        body = {"protocol": 1, "decks": ["1"], "reviews": [self.review(card_id, uid="x", base=base)]}
        self.col.remove_notes([self.col.get_card(card_id).nid])
        self.assertEqual(self.call("/v1/sync", body, token)[1]["error"], "other_profile")
        # Another collection, with cards of its own in Default.
        self.add("another", deck=1)
        self.col.db.execute("delete from revlog")
        self.assertEqual(self.call("/v1/sync", body, token)[1]["error"], "other_profile")
        self.assertIsNone(self.engine.ledger.result("x"))
        # The same collection, only the card was deleted.
        self.col.db.execute("insert into revlog values (?, ?, -1, 3, 1, 1, 0, 1, 1)", base, card_id)
        self.assertEqual(self.call("/v1/sync", body, token)[1]["results"], [{"uid": "x", "result": "missing"}])

    def test_texts_are_only_for_paired_devices_and_this_profile(self) -> None:
        card_id, = self.add("q")
        body = {"protocol": 1, "cards": [str(card_id)]}
        self.assertEqual(self.call("/v1/cards", body)[0], 401)
        token = self.pair()
        status, reply = self.call("/v1/cards", body, token)
        self.assertEqual((status, reply["cards"][0]["front"]), (200, "q"))
        self.assertEqual(self.call("/v1/cards", {**body, "collection": "other"}, token)[0], 409)
        self.assertEqual(self.call("/v1/cards", {"cards": ["x"]}, token)[0], 400)

    def test_bad_requests(self) -> None:
        token = self.pair()
        self.assertEqual(self.call("/v1/sync", {"protocol": 9}, token)[1]["error"], "protocol")
        self.assertEqual(self.call("/v1/sync", {"protocol": 1, "decks": ["x"]}, token)[0], 400)
        self.assertEqual(self.call("/v1/sync", {"protocol": 1, "reviews": {"a": 1}}, token)[0], 400)
        self.assertEqual(self.call("/v1/sync", {}, token, {"Content-Type": "text/plain"})[0], 415)
        self.assertEqual(self.call("/v1/media/..%2Fmain.anki2", token=token)[0], 404)
        self.assertEqual(self.call("/other", token=token)[0], 404)


@unittest.skipIf(NODE is None and not REQUIRE_ANKI, "node is not available")
class WindowTests(AddonTestCase):
    """gui.py with Anki's window stubbed."""

    def test_its_files_are_free_while_anki_replaces_the_add_on(self) -> None:
        # Windows neither moves nor deletes a folder with an open file in it.
        aqt, qt, utils = (types.ModuleType(name) for name in ("aqt", "aqt.qt", "aqt.utils"))
        for name in ("QAction QBuffer QDialog QImage QImageReader QIODevice QLabel QListWidget QListWidgetItem "
                     "QPushButton Qt QTimer QVBoxLayout qconnect").split():
            setattr(qt, name, type(name, (), {"__init__": lambda self, *args: None, "triggered": None}))
        qt.qconnect = lambda *_args: None
        utils.askUser = None
        hooks = aqt.gui_hooks = mock.MagicMock()
        window = aqt.mw = mock.MagicMock()
        window.addonManager.addonFromModule = lambda module: "1234"
        with socket.socket() as probe:
            probe.bind(("", 0))
            window.addonManager.getConfig.return_value = {"port": probe.getsockname()[1]}
        with mock.patch.dict(sys.modules, {"aqt": aqt, "aqt.qt": qt, "aqt.utils": utils}):
            from kindle_anki_sync import gui

        def call(hook, *args):
            hook.append.call_args[0][0](*args)

        with mock.patch.object(gui, "USER_FILES", self.dir / "user_files"):
            gui.setup()
            controller = gui.controller
            self.addCleanup(controller.close)
            self.assertIsNone(controller.ledger)
            call(hooks.profile_did_open)
            ledger = controller.ledger
            call(hooks.addon_manager_will_install_addon, None, "another")
            self.assertIsNotNone(controller.server)
            call(hooks.addon_manager_will_install_addon, None, "1234")
            self.assertIsNone(controller.server)
            with self.assertRaises(sqlite3.ProgrammingError):
                ledger.result("x")
            call(hooks.addon_manager_did_install_addon, None, "another")
            self.assertIsNone(controller.server)
            call(hooks.addon_manager_did_install_addon, None, "1234")
            self.assertIsNotNone(controller.server)
            self.assertIsNone(controller.ledger.result("x"))
            call(hooks.addons_dialog_will_delete_addons, None, ["other", "1234"])
            self.assertIsNone(controller.ledger)

            # Another program on the port: say what to do, not a number.
            with socket.socket() as other:
                other.bind(("", window.addonManager.getConfig.return_value["port"]))
                other.listen()
                controller.open()
                self.assertIsNone(controller.server)
                self.assertIn("another program", controller.error)
                self.assertNotIn("Errno", controller.error)
            controller.close()
            self.assertIn("odd", gui.start_problem(ValueError("odd"), 1))
            device = {"name": "Kindle Oasis 3", "paired": 86400}
            self.assertIn("Kindle Oasis 3 · paired 1970", gui.device_label(device))
            self.assertIn("last sync 20", gui.device_label({**device, "synced": 1_800_000_000}))
            with mock.patch("anki.lang.current_lang", "zh_CN"):
                self.assertIn("端口 8768", gui.start_problem(OSError(errno.EADDRINUSE, "x"), 8768))
                self.assertIn("配对于", gui.device_label(device))

    def test_a_code_that_no_longer_works_leaves_the_window(self) -> None:
        devices = Devices(self.dir / "devices.json")
        code = devices.new_code()
        self.assertEqual(devices.open_code(), code)
        with mock.patch("kindle_anki_sync.server.time.monotonic", return_value=time.monotonic() + 601):
            self.assertIsNone(devices.open_code())
        for _ in range(5):
            with self.assertRaises(ServiceError):
                devices.pair("x", "Kindle")
        self.assertIsNone(devices.open_code())


class AndroidCardsTests(AddonTestCase):
    """The Android app turns cards into Kindle cards with JavaScript; the
    add-on does it in Python. Both must give the same card."""

    def convert(self, card_ids: list[int], pictures) -> list:
        cards, models = [], {}
        for card_id in card_ids:
            card = self.col.get_card(card_id)
            model = card.note_type()
            models[str(model["id"])] = {
                "id": model["id"], "name": model["name"], "type": model["type"],
                "flds": [{"name": field["name"]} for field in model["flds"]],
                "tmpls": [{key: item[key] for key in ("ord", "qfmt", "afmt")} for item in model["tmpls"]],
            }
            cards.append({
                "question": card.question(), "answer": card.answer(), "ord": card.ord,
                "model": str(model["id"]), "fields": "\x1f".join(card.note().fields),
            })
        result = subprocess.run(
            [NODE, str(ROOT / "tests/node/run_phone_cards.js")], capture_output=True, text=True, timeout=30,
            encoding="utf-8", input=json.dumps({"cards": cards, "models": models, "pictures": pictures}))
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(result.stdout)

    def test_same_cards_as_the_add_on(self) -> None:
        for name in ("图 1.png", "b.png"):
            (Path(self.col.media.dir()) / name).write_bytes(PNG)
        choice = self.col.models.new("单选题")
        for name in ("题目", "选项", "答案", "解析"):
            self.col.models.add_field(choice, self.col.models.new_field(name))
        template = self.col.models.new_template("Card 1")
        template["qfmt"], template["afmt"] = "{{题目}}{{选项}}", "{{FrontSide}}<hr id=answer>{{答案}}{{解析}}"
        self.col.models.add_template(choice, template)
        self.col.models.add(choice)
        plain = [
            ("<b>q</b><br>line &amp; 2", "a<style>x{}</style><script>1</script>"),
            ("same", "same"), ("题干 A. 甲 B. 乙 C. 丙", "B 因为"), ("[sound:x.mp3]", "a"),
            ('图<img src="图 1.png">', '<img src="%E5%9B%BE%201.png"><img src=b.png>'),
            ('<img src="missing.png">', "a"), ('q <img src="https://example.com/x.png">', "a"),
            ("q", ""), ("{{not cloze", "\\ \" ' \u2028"),
            ("C30 的 f<sub>ck</sub>，10 m<sup>2</sup>", "<span style='color:red'>严禁</span>超载<b>𠮷</b>"),
            (r"\(f_{\mathrm{ck}} \geqslant 20\)<br>A. \(x^2\) B. \(\bar{x}\)", r"A \[\frac{1}{2}\]"),
        ]
        ids = [card_id for front, back in plain for card_id in self.add(front, back)]
        ids += self.add("正", "反", "Basic (and reversed card)")
        ids += self.add("capital?", "Paris", "Basic (type in the answer)")
        ids += self.add("{{c1::x::hint}} and {{c2::y {{c1::z}}}}", "extra", "Cloze")
        for fields in (("甲乙丙？", "一||二||三", "AC", "见书"), ("无答案", "一||二", "?", ""), ("少", "一", "A", "")):
            note = self.col.new_note(choice)
            note.fields = list(fields)
            self.col.add_note(note, self.deck)
            ids += [card.id for card in note.cards()]
        self.engine.snapshot([self.deck], 0)  # reads the note types
        expected = [self.engine._content(card_id) for card_id in ids]
        pictures = {name: self.engine.media.get(name) for name in ("图 1.png", "b.png")}
        for card_id, ours, theirs in zip(ids, expected, self.convert(ids, pictures)):
            with self.subTest(front=self.col.get_card(card_id).note().fields[0]):
                self.assertEqual(theirs, ours)
        self.assertGreater(sum(isinstance(card, dict) for card in expected), 12)

        # Without access to the pictures, only cards without any are sent.
        blocked = self.convert(ids, None)
        self.assertEqual(
            [index for index, card in enumerate(blocked) if card == "images_not_readable"], [4, 5])
        self.assertEqual(blocked[6], expected[6])


class PhoneTests(AddonTestCase):
    """The whole point: a second official client sees the Kindle's reviews."""

    def test_phone_gets_the_same_state(self) -> None:
        with socket.create_server(("127.0.0.1", 0)) as probe:
            port = probe.getsockname()[1]
        env = dict(os.environ, SYNC_USER1="u:p", SYNC_BASE=str(self.dir / "srv"),
                   SYNC_HOST="127.0.0.1", SYNC_PORT=str(port))
        server = subprocess.Popen([sys.executable, "-m", "anki.syncserver"], env=env,
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.addCleanup(server.wait, 10)
        self.addCleanup(server.terminate)
        cards = [self.add(f"q{i}")[0] for i in range(4)]
        for card_id in cards[:3]:
            self.mature(card_id, due=-1)
        for _ in range(50):
            try:
                auth = self.col.sync_login("u", "p", f"http://127.0.0.1:{port}/")
                # Anki 23.10 leaves this out and would go to the real AnkiWeb.
                auth.endpoint = f"http://127.0.0.1:{port}/"
                break
            except Exception:
                time.sleep(0.1)
        phone = self.open("phone").col

        def full(col, upload):
            col.sync_collection(auth, False)
            col.close_for_full_sync()
            col.full_upload_or_download(auth=auth, server_usn=None, upload=upload)
            col.reopen(after_full_sync=True)

        def sync(col):
            out = col.sync_collection(auth, False)
            self.assertEqual(out.required, out.NO_CHANGES)

        full(self.col, True)
        full(phone, False)
        # The phone reviews one card that the Kindle also reviewed offline.
        card = phone.get_card(cards[2])
        card.start_timer()
        phone.sched.answerCard(card, 3)
        sync(phone)
        sync(self.col)
        self.assertEqual(self.apply(
            self.review(cards[0], 3, ago=DAY), self.review(cards[2], 3, ago=90),
            self.review(cards[1], 1, ago=60), self.review(cards[3], 4)),
            ["applied", "reviewed_elsewhere", "applied", "applied"])
        sync(self.col)
        sync(phone)
        query = "select id, type, queue, due, ivl, factor, reps, lapses, data from cards order by id"
        self.assertEqual(phone.db.all(query), self.col.db.all(query))
        self.assertEqual(phone.db.all("select * from revlog order by id")[0][:2],
                         self.col.db.all("select * from revlog order by id")[0][:2])
        self.assertEqual(phone.db.scalar("select count() from revlog"), 4)


if __name__ == "__main__":
    unittest.main()
