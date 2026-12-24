<p align="right">
  <a href="SYNC_PROTOCOL.zh_CN.md">简体中文</a> · <strong>English</strong>
</p>

# Kindle Anki sync protocol

How a device gets cards from, and returns reviews to, the owner's own Anki.
There are two servers: the add-on in `anki-addon/`, inside Anki on a computer
or NAS, and the app in `android/`, next to AnkiDroid on a phone. The KOReader
plugin's `ankisync.lua` is one client and need not know which it talks to. Nothing here is Kindle-specific: any device
that can make an HTTP request and parse JSON can use it.

```
device  ⇄  add-on inside official Anki  ⇄  AnkiWeb  ⇄  phone
device  ⇄  Android app  ⇄  AnkiDroid    ⇄  AnkiWeb  ⇄  computer
     this protocol                 Anki's own sync
```

A device never talks to AnkiWeb and never sees its login. (The Kindle can also
run `kindle-engine/`, which speaks this protocol to the plugin on the Kindle
itself and syncs with a sync server; see its README.) Anki renders the
cards and has the last word on every schedule. A device has two ways to study
between syncs:

- **Coming days.** Anki sends the cards of the next days with the intervals for
  each button. The device only remembers which button was pressed. Enough for a
  very small device, and all the phone app can offer.
- **Whole decks** (`"full": true`, add-on only). Anki sends the state of every
  card and the deck's options. The device schedules by itself, with the
  algorithm Anki uses, for as long as it is offline.

Either way it hands back what was answered and when. Anki enters that day by
day, and the state in the next reply replaces the device's own.

## Basics

- HTTP/1.1, port `8768`, home LAN only. Bodies are JSON (UTF-8); a POST needs
  `Content-Type: application/json` and `Content-Length`, at most 8 MiB.
- Protocol version: `1`. `/v1/sync` refuses any other number.
- Every request except `/v1/info` and `/v1/pair` carries
  `Authorization: Bearer <token>`.
- Card, deck and review ids are longer than 32 bits. The server sends them as
  text; send them back as text.
- An error is a status other than 200 with `{"error": "<code>", "message": "…"}`.
  Act on the code; the message is for logs.

| code | status | meaning |
|---|---|---|
| `not_paired` | 401 | unknown token: pair again |
| `pairing_closed` | 403 | no code is open, it expired, or it was tried wrongly 5 times |
| `wrong_code` | 403 | code does not match |
| `other_profile` | 409 | Anki has a different profile open, or was emptied or replaced: keep the reviews |
| `anki_busy` | 503 | no profile open, or Anki did not answer in time |
| `phone_not_ready` | 503 | phone: AnkiDroid is missing, or access to it is not allowed; the app says which |
| `protocol` | 400 | update the device or the add-on |
| `bad_request`, `too_large` | 4xx | unusable request |
| `not_found` | 404 | unknown address or image (the phone app has no `/v1/cards`) |
| `failed` | 500 | unexpected error in Anki |
| `full_sync_needed` | 409 | the owner must click Sync in Anki and choose a side first; nothing was entered, because choosing AnkiWeb's side would discard it |

## Requests

### `GET /v1/info`

`{"app": "kindle-anki-sync", "protocol": 1}`. No token needed. Answers at once:
the Kindle asks it before a sync and gives up after 10 seconds of silence, since
the sync itself may take minutes.

### `POST /v1/pair`

`{"code": "123456", "name": "Kindle"}` → `{"token": "…", "protocol": 1}`.

The owner opens a code in Anki (**Tools → Kindle Anki Sync… → Pair a new
device**). It has 6 digits, lasts 10 minutes, and works once. `name` is what the
list of paired devices shows; the Kindle sends its model ("Kindle Paperwhite 5").

### `GET /v1/decks`

```json
{"collection": "9f…", "decks": [
  {"id": "1766480000000", "name": "Law::Contracts", "new": 20, "learn": 1, "review": 35, "total": 812}
]}
```

`collection` identifies the open Anki profile. Store it and send it with each
sync. Filtered and empty decks are not listed.

### `POST /v1/sync`

```json
{
  "protocol": 1,
  "collection": "9f…",
  "decks": ["1766480000000"],
  "ahead_days": 2,
  "reviews": [
    {"uid": "5e0c…", "card": "1766480000123", "rating": 3,
     "at": "1766490000000", "took": 8200, "base": "1766400000000"}
  ]
}
```

- `decks`: decks to fetch. A deck includes its subdecks.
- `full`: `true` asks for whole decks. A server that cannot do that ignores it,
  so look at `all` in the reply.
- `ahead_days`: 0–7, default 2, not used for whole decks. Also send cards for
  the coming days, so the device can stay offline.
- `reviews`: everything not yet answered for, in any order.
  - `uid`: unique per review, made up by the device. It makes a resend safe.
  - `rating`: 1 Again, 2 Hard, 3 Good, 4 Easy.
  - `at`: when it was answered, epoch milliseconds, as text.
  - `took`: milliseconds spent on the card.
  - `base`: the card's `base` from the sync that delivered it.
  - `action`: `"suspend"` instead of a `rating` when the owner never wants to
    see the card again. Anki suspends it, even if another device reviewed it.

The server has Anki sync with AnkiWeb first, enters the reviews, has Anki
sync again if any were entered, and then answers. That can take a minute or
more: allow 180 seconds of silence, and one more for each review. Every review
is saved to disk by itself, which takes a slow NAS a moment.

```json
{
  "collection": "9f…",
  "ankiweb": "ok",
  "results": [{"uid": "5e0c…", "result": "applied"}],
  "now": 1766490100,
  "day_end": 1766520000,
  "decks": [{"id": "1766480000000", "name": "Law::Contracts", "skipped": {"image_occlusion": 2}, "cards": []}]
}
```

`ankiweb`: `ok`; `off` (Anki is not logged in); `failed` (offline, or AnkiWeb
refused); `later` (phone: AnkiDroid holds the reviews and passes them on at its
next own sync). `full_sync_needed` here means that AnkiWeb asked for it only
after the reviews were entered. In all these cases the reviews are in Anki; only
the other devices have to wait. When AnkiWeb asks for a full sync at the start,
the whole request is refused with the error `full_sync_needed` instead.

`results` has one entry per review:

| result | meaning |
|---|---|
| `applied` | entered in Anki (or the card suspended there) |
| `duplicate` | was already entered by an earlier sync; a review that was refused then gets that result again |
| `reviewed_elsewhere` | the card was reviewed on another device after this one got it; that review stands |
| `missing`, `suspended` | the card is deleted or suspended in Anki |
| `invalid` | unusable entry |

Every one of these is final. **Drop a review only when its `uid` is in
`results`.** A review Anki failed on is left out of `results`. In that case, and
after any error or a lost reply, keep it and send it again. Do not show the card
until then, even if the new decks contain it: it would be counted twice.

`now` and `day_end` (the end of Anki's current study day) are epoch seconds.

### Cards of the coming days

Each deck has at most 500 cards. Each request replaces the device's copy of
the deck. `skipped` counts cards a small screen cannot show, by reason.

A card has the fields of a pack card ([PACK_FORMAT.md](PACK_FORMAT.md)):
`type` (`short_answer` or `choice`), `front`, `back`, and where they apply
`options`, `correct_indices`, `mode`, `expected_answers`, `front_images`,
`back_images`, `front_marks`, `back_marks`. Text is plain, without HTML. Added
for sync:

- `id`, `base`: return both with the review.
- `day`: 0 is today; 1 and up are the days after `day_end`.
- `due_at`: epoch seconds for a card in short learning steps, otherwise 0.
- `buttons`: four entries, Again to Easy: `secs` until the card returns, and
  Anki's own `label`, empty for later days. They hold for the first answer
  only. A device may show a card again when `secs` is below a day; it should
  send every answer, and Anki decides the schedule.

### Whole decks

A deck in the reply to `"full": true`:

```json
{
  "id": "1766480000000", "name": "Law::Contracts", "all": true, "media": "5c1f…",
  "fields": ["id", "v", "kind", "due", "ivl", "s", "d", "ease", "left", "lapses", "seen", "base", "note", "group", "held"],
  "cards": [["1766480000123", "a01b2c3d4e-5f6a7b", 2, 3, 24, 26.4, 5.1, 2.5, 0, 1, 1764300000, "1764300000123", 0, 0, 0]],
  "groups": [{"parent": -1, "deck": "1766480000000", "above": false, "fsrs": true, "…": "…"}],
  "new_ignores_reviews": false, "learn_ahead": 1200, "new_mix": 0
}
```

`cards` has a row for every card that is not suspended, however many there are;
`fields` names the columns. Read them by name, since columns may be added. New
cards come last, in the order Anki would introduce them.

| field | meaning |
|---|---|
| `id`, `base` | return both with a review |
| `v` | changes when the card's content may have changed: before the `-` with the note, after it with the add-on's converter |
| `kind` | 0 new, 1 learning, 2 review, 3 relearning |
| `due` | days from today, below 0 when late; for a card in short steps the epoch second; 0 for a new card |
| `ivl` | current interval in days |
| `s`, `d` | FSRS stability and difficulty; 0 when unknown |
| `ease` | SM-2 ease factor, e.g. 2.5 |
| `left` | learning steps left |
| `lapses` | times forgotten |
| `seen` | epoch second of the last review |
| `note` | cards with the same number are siblings |
| `group` | index in `groups` |
| `held` | 1: buried until `day_end` |

`groups` has the options of the deck and each subdeck, and of the decks above
when their limits count too. `parent` is an index in the same list, -1 for none.
`deck` is the deck's id. `above` marks a deck above: other decks the device has
may share it, and then an answer there uses up its limits as well.

- Algorithm: `fsrs`, `w` (always 21 weights, FSRS-6), `retention`, `short_term`,
  `short_with_steps`, and two rules that Anki changed in 26.08: `hard_weakens`
  (Hard on the same day may lower the stability, before) and `keeps_interval`
  (an interval that would shrink by no more than chance stays, since); for SM-2
  `ease`, `hard`, `easy`, `factor`, `lapse`, `min_lapse`; for both `max` (days), `graduate`, `easy_days`.
- Steps in seconds: `learn`, `relearn`.
- Leeches: `leech`, `leech_suspends`.
- Limits per day: `new_limit`, `review_limit`; for today alone
  `new_limit_today`, `review_limit_today`; already used today `new_done`,
  `review_done`.
- Siblings: `bury_new`, `bury_review`, `bury_learning`.

For the whole deck: `new_ignores_reviews` (new cards do not count against the
review limit), `learn_ahead` (seconds a learning card may come early when
nothing else is left), `new_mix` (0 mixed with reviews, 1 after them, 2 before).

Anki adds a little chance to long intervals, so its result can differ from the
device's by a day or two. Its result is the one that counts. How the plugin
does all this is in `fsrs.lua`, `ankischedule.lua` and `ankideck.lua`, tested
against answers recorded from Anki.

### `POST /v1/cards`

The content of cards of whole decks. Ask for those that are new or have another
`v` than the copy on the device, the ones needed first in front. Until the new
content is here, do not show a card whose note has changed; one where only the
part of `v` after the `-` differs can still be studied.

`{"protocol": 1, "collection": "9f…", "cards": ["1766480000123"]}`, at most 200
ids → `{"cards": [ … ]}`. Each has `id` and the fields of a pack card, as above, or
`skip` with the reason a small screen cannot show it. A deleted card is
left out. `images_missing: true` means that a picture is not in Anki's media
folder. The deck's `media` changes when a picture that a card asked for has
arrived, or is another one now: then ask again for the cards with
`images_missing` and for those that have images.

### `GET /v1/media/<name>`

The bytes of an image named in a card since Anki started. A name changes when its file
changes, so cache by name. The add-on shrinks images to 1200 pixels on the
long side. After Anki restarts, sync or fetch
the card again before its images.

## What Anki does with a review

- It is entered through Anki's scheduler (SM-2 or FSRS, whichever the owner
  uses) with the time it was answered.
- A review from an earlier study day is scheduled from that day and does not
  use up today's limits. Anki keeps the exact time of each card's last review
  only since 25.07.5, hence the add-on's minimum.
- A time in the future, or before the card's last review, is replaced by the
  time of the sync.
- On the phone, AnkiDroid takes no other time than now, so every review counts
  for the moment of the sync, and the day is taken to end at 4:00.
- The add-on keeps the `uid` of each review in its `user_files`, which Anki
  preserves when the add-on is updated. The app keeps them in its own storage.
