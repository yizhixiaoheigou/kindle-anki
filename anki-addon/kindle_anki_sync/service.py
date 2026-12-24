# Kindle Anki sync add-on: one sync, start to finish.
# Copyright (c) 2026 yizhixiaoheigou. License: AGPL-3.0-or-later.
"""Order of a sync: let Anki fetch what other devices did, enter the
device's reviews, let Anki send them on, then hand out fresh cards. Fetching
first is what lets the engine see a card was already reviewed on the phone.
"""

from __future__ import annotations

import hashlib
import time
from typing import Any, Callable

from .server import ServiceError

DEFAULT_AHEAD_DAYS = 2


class Service:
    """``run(task)`` runs ``task(engine)`` with exclusive use of the
    collection; ``ankiweb(media)`` has Anki do its own sync and returns
    ``ok``, ``off``, ``failed`` or ``full_sync_needed``."""

    def __init__(
        self,
        run: Callable[[Callable[[Any], Any]], Any],
        ankiweb: Callable[[bool], str],
        profile: Callable[[], str],
    ) -> None:
        self._run, self._ankiweb, self._profile = run, ankiweb, profile

    def _collection_id(self) -> str:
        return hashlib.sha256(self._profile().encode("utf-8")).hexdigest()[:16]

    def decks(self) -> dict[str, Any]:
        return {"collection": self._collection_id(), "decks": self._run(lambda engine: engine.decks())}

    def media(self, name: str) -> bytes | None:
        # Only reads a file named in the last snapshot; no collection access.
        return self._run(lambda engine: engine.media_bytes(name))

    def _same_profile(self, body: dict[str, Any]) -> str:
        collection = self._collection_id()
        if body.get("collection") not in (None, "", collection):
            # Another Anki profile is open; its cards are not these cards.
            raise ServiceError(409, "other_profile", "Anki has a different profile open")
        return collection

    def cards(self, body: dict[str, Any]) -> dict[str, Any]:
        """The texts of cards named in the last ``full`` sync."""

        card_ids = _ids(body.get("cards"), "card")
        self._same_profile(body)
        return {"cards": self._run(lambda engine: engine.cards(card_ids))}

    def sync(self, body: dict[str, Any], device: str = "") -> dict[str, Any]:
        reviews = body.get("reviews") or []
        ahead = body.get("ahead_days", DEFAULT_AHEAD_DAYS)
        if not isinstance(reviews, list) or not isinstance(ahead, int):
            raise ServiceError(400, "bad_request", "reviews and decks must be lists")
        deck_ids = _ids(body.get("decks"), "deck")
        full = body.get("full") is True
        collection = self._same_profile(body)

        self._run(lambda engine: engine.finish_interrupted())
        ankiweb = self._ankiweb(True)
        if ankiweb == "full_sync_needed":
            # The owner has to choose a side in Anki. "Download" would throw
            # away reviews entered now, so they wait on the device.
            raise ServiceError(409, "full_sync_needed", "Anki must sync with AnkiWeb by hand first")
        if reviews and deck_ids and self._run(lambda engine: engine.foreign(deck_ids, reviews)):
            raise ServiceError(409, "other_profile", "Anki has none of this device's decks and cards")
        results = self._run(lambda engine: engine.apply_reviews(reviews, device)) if reviews else []
        if ankiweb == "ok" and any(item["result"] == "applied" for item in results):
            ankiweb = self._ankiweb(False)
        decks, day_end = self._run(
            lambda engine: (engine.snapshot(deck_ids, ahead, full), engine.col.sched.day_cutoff)
        )
        return {
            "collection": collection,
            "ankiweb": ankiweb,
            "results": results,
            "decks": decks,
            "now": int(time.time()),
            "day_end": day_end,
        }


def _ids(values: Any, kind: str) -> list[int]:
    try:
        if not isinstance(values or [], list):
            raise ValueError
        return [int(value) for value in values or []]
    except (TypeError, ValueError):
        raise ServiceError(400, "bad_request", f"{kind} ids must be a list of numbers") from None
