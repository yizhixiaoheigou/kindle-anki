# Kindle Anki sync add-on: a whole deck's schedule, without the cards' text.
# Copyright (c) 2026 yizhixiaoheigou. License: AGPL-3.0-or-later.
"""What a device needs to schedule a deck by itself between two syncs: the
state of every card, and the options of each subdeck. Only reads.

Reads the card table directly: a deck can have tens of thousands of cards.
"""

from __future__ import annotations

import hashlib
import json
import math
from pathlib import Path
from typing import Any, Iterable

from anki.utils import point_version

DAY = 86400
QUEUE_SUSPENDED = -1
QUEUE_LEARNING = 1
FIRST_EPOCH_DUE = 1_000_000_000

FIELDS = [
    "id", "v", "kind", "due", "ivl", "s", "d", "ease", "left", "lapses", "seen", "base", "note", "group", "held",
]

# Weights Anki uses while the owner has not optimised any: FSRS-6, 5 and 4.5.
_FSRS_6 = [
    0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194, 0.001, 1.8722, 0.1666, 0.796, 1.4835,
    0.0614, 0.2629, 1.6483, 0.6014, 1.8729, 0.5425, 0.0912, 0.0658, 0.1542,
]
_FSRS_5 = [
    0.40255, 1.18385, 3.173, 15.69105, 7.1949, 0.5345, 1.4604, 0.0046, 1.54575, 0.1192, 1.01925,
    1.9395, 0.11, 0.29605, 2.2698, 0.2315, 2.9898, 0.51655, 0.6621,
]
_FSRS_4 = [
    0.4872, 1.4003, 3.7145, 13.8206, 5.1618, 1.2298, 0.8975, 0.031, 1.6474, 0.1367, 1.0461,
    2.1072, 0.0793, 0.3246, 1.587, 0.2272, 2.8755,
]


# Anki changed two details of FSRS with this version (as point_version()).
_FSRS_CHANGED = 260800


def _weights(config: dict[str, Any]) -> list[float]:
    """The 21 weights of FSRS-6; older sets are carried over as Anki does."""

    chosen = next(
        (config[key] for key in ("fsrsParams6", "fsrsParams5", "fsrsWeights") if config.get(key)), None
    )
    if chosen is None:
        chosen = _FSRS_6 if "fsrsParams6" in config else _FSRS_5 if "fsrsParams5" in config else _FSRS_4
    weights = [float(value) for value in chosen]
    if len(weights) == 17:
        weights[4] += 2 * weights[5]
        weights[5] = math.log(3 * weights[5] + 1) / 3
        weights[6] += 0.5
        weights += [0.0, 0.0]
    if len(weights) == 19:
        weights += [0.0, 0.5]
    return weights if len(weights) == 21 else list(_FSRS_6)


def _limit(deck: dict[str, Any], config: dict[str, Any], kind: str, today: int) -> tuple[int, int]:
    """The deck's daily limit, and the one for today only if it has one."""

    usual = deck.get(f"{kind}Limit")
    if usual is None:
        usual = config["new" if kind == "new" else "rev"]["perDay"]
    special = deck.get(f"{kind}LimitToday")
    if isinstance(special, dict) and special.get("today") == today:
        return int(usual), int(special.get("limit", usual))
    return int(usual), int(usual)


def _options(col: Any, deck: dict[str, Any], today: int) -> dict[str, Any]:
    config = col.decks.config_dict_for_deck_id(deck["id"])
    new, review, lapse = config["new"], config["rev"], config["lapse"]
    new_limit, new_now = _limit(deck, config, "new", today)
    review_limit, review_now = _limit(deck, config, "review", today)

    def done(key: str) -> int:
        day, count = deck.get(key) or (0, 0)
        return int(count) if day == today else 0

    weights = _weights(config)
    retention = deck.get("desiredRetention") or config.get("desiredRetention") or 0.9
    return {
        "fsrs": bool(col.get_config("fsrs", False)),
        "w": weights,
        "retention": retention / 100 if retention > 1 else retention,
        # Anki leaves short steps to FSRS only when the weights say something about them.
        "short_term": weights[17] > 0 and weights[18] > 0,
        "short_with_steps": bool(col.get_config("fsrsShortTermWithStepsEnabled", False)),
        "hard_weakens": point_version() < _FSRS_CHANGED,
        "keeps_interval": point_version() >= _FSRS_CHANGED,
        "learn": [max(1, round(step * 60)) for step in new["delays"]],
        "relearn": [max(1, round(step * 60)) for step in lapse["delays"]],
        "graduate": int(new["ints"][0]),
        "easy_days": int(new["ints"][1]),
        "ease": new["initialFactor"] / 1000,
        "hard": review.get("hardFactor", 1.2),
        "easy": review["ease4"],
        "factor": review["ivlFct"],
        "max": int(review["maxIvl"]),
        "lapse": lapse["mult"],
        "min_lapse": int(lapse["minInt"]),
        "leech": int(lapse["leechFails"]),
        "leech_suspends": lapse["leechAction"] == 0,
        "new_limit": new_limit,
        "new_limit_today": new_now,
        "new_done": done("newToday"),
        "review_limit": review_limit,
        "review_limit_today": review_now,
        "review_done": done("revToday"),
        "bury_new": bool(new.get("bury")),
        "bury_review": bool(review.get("bury")),
        "bury_learning": bool(config.get("buryInterdayLearning")),
    }


def content_version(files: Iterable[Path]) -> str:
    """Changes with the code that turns a note into a card."""

    digest = hashlib.sha1()
    for file in files:
        digest.update(file.read_bytes())
    return digest.hexdigest()


def versions(col: Any, code: str, cards: Iterable[tuple[int, int, int]]) -> list[str]:
    """For (note modified, note type, template) of each card, a short text that
    changes when the card's content does. The part after "-" is that of our own
    code: a device may go on using such a text until it has the new one."""

    changed = dict(col.db.all("select id, mtime_secs from notetypes"))
    return [
        hashlib.sha1(f"{modified}|{model}|{changed.get(model)}|{order}".encode()).hexdigest()[:10]
        + "-" + code[:6]
        for modified, model, order in cards
    ]


def snapshot(col: Any, deck_id: int, code: str) -> dict[str, Any]:
    today = col.sched.today
    decks, places = [], {}
    for name, child in sorted(
        (col.decks.name(did), did) for did in col.decks.deck_and_child_ids(deck_id)
    ):
        if col.decks.is_filtered(child):
            continue  # it has no options, and its cards are only on loan
        places[child] = len(decks)
        decks.append(col.decks.get(child))
    groups = []
    marks = ",".join(str(int(did)) for did in places)
    own = len(decks)
    if col.get_config("applyAllParentLimits", False):
        # The decks above have no cards here, but their limits hold too.
        for deck in col.decks.parents(deck_id):
            places[deck["id"]] = len(decks)
            decks.append(deck)
    for deck in decks:
        parent = next(
            (places[up["id"]] for up in reversed(col.decks.parents(deck["id"])) if up["id"] in places), None
        )
        groups.append({
            "parent": -1 if parent is None else parent,
            # A deck above can limit several decks the device has.
            "deck": str(deck["id"]), "above": places[deck["id"]] >= own,
            **_options(col, deck, today),
        })
    rows = col.db.all(
        "select c.id, c.nid, c.did, c.ord, c.type, c.queue, c.due, c.ivl, c.factor, c.lapses, c.left,"
        " c.data, n.mod, n.mid from cards c join notes n on n.id = c.nid"
        f" where c.did in ({marks}) and c.queue != {QUEUE_SUSPENDED}"
    )
    last = dict(col.db.all(
        "select cid, max(id) from revlog where cid in"
        f" (select id from cards where did in ({marks})) group by cid"
    ))
    known = versions(col, code, ((row[12], row[13], row[3]) for row in rows))
    top = col.decks.config_dict_for_deck_id(deck_id)
    gather = top.get("newGatherPriority", 0)

    def shuffled(number: int) -> str:
        return hashlib.sha1(str(number).encode()).hexdigest()

    def order(row: Any) -> tuple[Any, ...]:
        """New cards in the order the deck's options ask for."""
        if gather == 1:
            return (row[6], row[3])
        if gather == 2:
            return (-row[6], row[3])
        if gather == 3:
            return (shuffled(row[1]), row[3])
        if gather == 5:
            return (shuffled(row[0]),)
        if gather == 4:
            return (places[row[2]], shuffled(row[1]), row[3])
        return (places[row[2]], row[6], row[3])

    fsrs = groups[0]["fsrs"]
    notes: dict[int, int] = {}
    cards = []
    paired = [(row, version) for row, version in zip(rows, known)]
    paired.sort(key=lambda item: (item[0][4] == 0, order(item[0]) if item[0][4] == 0 else (item[0][0],)))
    for row, version in paired:
        (card_id, note_id, did, _, kind, queue, due, interval, factor, lapses, left, data, _, _) = row
        try:
            memory = json.loads(data) if data else {}
        except ValueError:
            memory = {}
        base = last.get(card_id, 0)
        if kind == 0:
            due = 0
        elif due < FIRST_EPOCH_DUE:
            due -= today
        if fsrs and kind != 0 and not memory.get("s"):
            state = getattr(col._backend.compute_memory_state(card_id), "state", None)
            if state is not None and state.stability:
                memory = {"s": state.stability, "d": state.difficulty}
        cards.append([
            str(card_id), version, kind, due, interval, memory.get("s") or 0, memory.get("d") or 0,
            factor / 1000, left % 1000, lapses, memory.get("lrt") or base // 1000, str(base),
            notes.setdefault(note_id, len(notes)), places[did], int(queue < QUEUE_SUSPENDED),
        ])
    return {
        "fields": FIELDS,
        "cards": cards,
        "groups": groups,
        "new_ignores_reviews": bool(col.get_config("newCardsIgnoreReviewLimit", False)),
        "learn_ahead": int(col.get_config("collapseTime", 1200)),
        "new_mix": int(top.get("newMix", 0)),
    }
