---
knowledge-role: project-history
---
# Kindle Anki — project history

One milestone chain from the first release to now. What is current and what
to do next lives in [HANDOFF.md](HANDOFF.md); commit-level detail lives in git
and [CHANGELOG.md](../CHANGELOG.md). Single-language by design (see AGENTS.md).

## 2026-09-15 — 0.1.0: plugin and desktop converter (`d058987`, tag `v0.1.0` at `97b7cd7`)

- Shipped the KOReader plugin (short-answer and choice cards, day-based SM-2,
  AI explain) and the Tk desktop converter with its `:8766` LAN pack server.
- First audit (`docs/AUDIT.md`, local only, git-ignored) found H1–H2 and
  M1–M9; all were fixed the same day (`5a5d9f2`, `fe73f0e`).
- An independent review (`docs/AUDIT-2026-09-15-independent-review.md`, local
  only) added N1–N6. They stayed open until 2026-10-07 (below).
- Type-free AI setup: keys pasted in the converter, pulled to the Kindle with a
  4-digit pairing code (`97b7cd7`).
- The converter window redesign ([converter-ui-redesign.md](converter-ui-redesign.md),
  historical) landed in the same release.

## 2026-09-17 — AI-assisted setup guide

- [SETUP_WITH_AI.md](SETUP_WITH_AI.md): hand the page to any AI assistant and
  plug in USB; it installs the plugin and imports packs, and points to (never
  teaches) jailbreaking.

## 2026-09-29 — browser import on the Kindle (`59c709e`)

- The plugin serves `:8767`: a phone or computer browser converts the `.apkg`
  with a JS port of the Python pipeline and uploads the finished pack. Node vs
  Python conformance tests pin the two converters together.

## 2026-10-07 — old-KOReader fix and a full audit

- A user on KOReader older than v2026.07 saw raw HTML on cards: `TextViewer`
  only renders HTML since koreader#15588. The plugin now detects
  `TextViewer.html_text_formats` and falls back to plain text, with images in
  `ImageViewer` (`3a086f7`). Verified in a Lua harness only.
- Audit of the whole project; fixes on `main`:
  - N1/N2: converter pairing locks after 5 wrong codes, `secrets` codes, key
    file 0600 (`65cd60c`).
  - N3: plugin rejects packs whose cards would crash the review UI (`b37091a`).
  - `:8767` refuses cross-site uploads and DNS rebinding (`b807d78`).
  - Zip extraction moved to KOReader's `ffi/archiver` (the old code required a
    non-existent `ffi/archive`); the `unzip` fallback fails closed (`089eb9a`).
  - Import page idles at 0.5 s polling and stops after 30 minutes (`bf35365`).
  - N5/N6: study day follows local midnight; Language menu (`95407b2`).
  - Duplicate imports are reported, downloads capped (`6eaeaab`, `668b9d1`).
  - AI HTTPS does not verify certificates: documented in SECURITY.md, not
    fixed (`822d476`).
  - CI installs Lua and node and fails instead of skipping (`4fb65d7`).
- Left open: N4 (the Python schedule mirror can drift from `schedule.lua`;
  a Lua schedule harness now covers the day boundary only).
- Pitfall: `for _, x in ...` rebinds the `_` translator; calling `_()` inside
  the loop crashes KOReader. A static test now rejects it.

## 2026-10-07/08 — UI redesign and wireless deploy (merged into `main` 2026-10-08)

- Plugin: full-screen pack list with today's counts, deck screen with today's
  plan and counted actions, single-deck packs skip the deck list, answer
  screen with the question above the answer and ratings in one row, round
  summary; menu moved from Tools → More tools to Tools (`42400fa`, `70b31b5`).
- Browser page: Import / Packs / AI tabs, front/back toggles with a live
  Kindle preview of the first note, one convert-and-send button (`42400fa`).
- The redesign introduced the `_` shadowing crash in Manage packs; found from
  `crash.log` and fixed (`8847327`).
- `scripts/kindle-deploy.sh` installs over KOReader's SSH server (key only,
  port 2222), verifies MD5s, keeps a rollback copy, and restarts KOReader
  through the plugin's developer hook, which only runs on a Kindle with the
  `/mnt/us/kindle-anki/dev-remote-restart` marker (`79417eb`, `8cfd6ea`).
  Never kill KOReader instead: it drops unsaved settings and progress.
- The plugin now flushes batched progress on KOReader's FlushSettings
  (`8cfd6ea`).

## 2026-10-08/09 — phone-first setup, one AI setting, first push since 0.1.0

- The Import via browser screen shows the page address as a QR code
  (KOReader's `QRWidget`, built in `pcall` with the old text box as
  fallback). The page detects WeChat and other in-app browsers and says how
  to open it in the phone's browser (`91c03c8`).
- AI uses only the Kindle's own settings; a pack's `ai` block is ignored,
  which retired the 2026-09 pack-endpoint consent prompt (audit H2's
  mitigation). AI settings got the same three routes as Import packs; the
  browser route's QR code opens the page's AI tab via `#ai` (`aa75187`,
  `aa69f6c`).
- DeepSeek (`https://api.deepseek.com`, `deepseek-flash`) is pre-filled while
  the Kindle has no AI settings; `/api/info` exposes only `ai_configured`
  (`8232f84`).
- The maintainer's Kindle was reset to a first-run state on 2026-10-08 (old
  data backed up off the device).
- READMEs and guides rewritten around the phone flow, with browser-page
  screenshots (`f66cd9a`). 28 commits pushed on 2026-10-09; the first CI run
  that installs Lua passed on Python 3.11–3.13 (Actions run 37877814101).

## 2026-10-20 — 0.2.0: a user report, then a release review

- A user's `.apkg` failed with "no importable cards". It was Anki's default
  export: cards in the zstd `collection.anki21b`, plus a placeholder
  `collection.anki2` the converters had been reading. Both converters now
  refuse such files with re-export steps (`741bc41`). Read directly since
  2026-12-23.
- The same branch added Cloze cards, image-only sides, and skip reasons in
  the all-skipped error (`d0ce50e`).
- The release review had three readers. One sub-agent fed real and synthetic
  decks through both converters, and one read the plugin. Command Code on
  the Mac, running DeepSeek, reviewed the branch diff; Codex was unavailable.
  Its findings were fixed in a plugin commit and a converter commit:
  - plugin: ".." in pack names, unflushed progress, image-only fronts, AI
    with images;
  - converter: subdeck titles, option images, reverse and type-in
    templates, one-line options, tables, answer parsing, URL-encoded image
    names, browser memory.
- The Windows build needed a Windows PC that was not reachable. Since the
  browser page already converted everything, the computer converter became
  that page as one offline HTML file (`packaging/build_standalone_html.py`),
  and the release dropped the PyInstaller apps and the Python fallback zip.
  The Tk app stays runnable from source.
- Published on GitHub 2026-10-21 (UTC): plugin zip and offline HTML; CI passed
  on `30b4f7f`.

## 2026-12-23 — Anki sync v1

- The owner named the missing Anki sync as the main weakness and wanted
  something other devices could use too (Kindle, KOReader, later ESP32).
- Logging in to AnkiWeb from the Kindle was rejected: its terms allow only
  Anki, AnkiMobile, AnkiDroid and AnkiUniversal. Instead an add-on inside the
  owner's Anki serves cards on the LAN and enters the reviews; Anki does its
  own sync. The old "progress never leaves the Kindle" boundary in AGENTS.md
  now covers imported packs only.
- Scheduling stays in Anki, so a device needs no scheduler. A review is
  dropped from the Kindle only after Anki has answered for its uid.
- Late reviews: Anki schedules from today, so the add-on moves the card forward by
  the days missed, answers, and moves it back. When the phone reviewed the
  card in between, the phone's review stands.
- Merged to Gitea `main` the same day (`1e96157`).

## 2026-12-23 — after a look at similar projects

- About 14 Anki-on-e-ink projects were surveyed. The owner approved four
  steps in this order: undo, pack updates that keep progress, Anki's default
  export, Anki always on at the NAS. They also set a rule: design and write
  our own, and use other projects as reference only.
- Undo goes back to the start of the round (`7129f43`). A synced review can be
  taken back until it has been sent.
- A new version of a pack replaces the old one; cards are matched by Anki's
  card id, then by text, and keep their progress (`fbb1bf3`).
- Both converters read the default export (`bd71ff0`): a zstd decoder written
  from RFC 8878 in Python and in JS, and the newer tables translated to the
  JSON the converters already used, so conversion itself did not change. One
  deck exported both ways by Anki 23.10 to 26.11 gives identical packs.
- `anki-server/` runs the official desktop Anki on a VNC screen in a container.
  The screen is there because only Anki itself may ask for the AnkiWeb login.

## 2026-12-23 — a finished way to sync for everybody

- The owner wants ready-made parts for every platform, open source. Decision:
  the add-on covers Mac, Windows and Linux inside the official Anki, the
  container covers a NAS, and a small Android app covers people whose cards
  are in AnkiDroid. Anki on the iPhone lets no other app in, so there it takes
  a computer or a NAS. One Kindle plugin and one protocol for all.
- `android/` (`0f33d43`): Java without libraries. Cards are converted by the
  browser converter's own `convert.js` in a hidden WebView, so there is no
  third copy of the rules. AnkiDroid's quirks are listed in
  `android/README.md`.
- An independent review of the app, then tests on emulated Android 7, 14 and
  16, led to `4e14283` and `1d8ef17`. The lesson: Anki and AnkiDroid hold a
  prepared study queue and then take an answer only for the card at its top.
  AnkiDroid hides that behind an error window; in the add-on it broke the
  sync of anyone not logged in to AnkiWeb who answered out of order. Earlier
  tests had answered in order or synced with AnkiWeb first, which clears the
  queue.
- Trying the container on ARM showed that it did not start there: Qt needs a
  newer Debian and four more libraries on ARM.
- The owner asked for a review of the screens and of what each button leads to
  (`a05fb76`, `041b8c3`), then approved the merge to Gitea `main`.

- Late reviews, checked with a shifted clock: the same answers given daily in Anki,
  or on the Kindle and synced on day 3, leave the same intervals, due dates and
  history. That found three faults (`373bcbc`), the worst: reviews were entered
  although AnkiWeb asked for a full sync, where "Download" loses them.

## 2026-12-23 — what cards look like and when they return

- Asked what else could be better, the owner picked three of four proposals:
  cards that show wrongly, coarse scheduling of imported packs, and comfort
  while studying.
- Text stays plain in packs, with marks beside it, so older plugins and small
  devices still show something that reads right.
- `schedule.lua` went from SM-2 to our own FSRS-6 with fixed default weights;
  fitting them to the owner's reviews was left out. An old interval is taken as
  the stability, so nobody starts over.
- KOReader's Chinese font has no bold face, and its HTML renderer
  draws `<b>` there like ordinary text: such characters get a thicker outline
  (`-webkit-text-stroke-width`) instead.

## 2026-12-23 — the Kindle schedules synced decks itself

- The owner did not agree with fetching two days of cards and leaving all
  scheduling to Anki: a sync should bring all cards, the Kindle should use the
  same algorithm as Anki, and a sync should hand over the record of answers.
  This replaces the earlier rule that a device needs no scheduler.
- Anki's result stays final. Anki varies long intervals by chance, so two
  schedulers can never agree to the day; replacing the Kindle's state at each
  sync keeps them from drifting apart.
- State on the Kindle is the last snapshot plus a replay of the unsent answers.
  So undo is a replay of one less, and nothing has to be merged.
- Comparing with Anki found what no document says: an interval that would shrink
  only slightly stays (since 26.08), Hard on the same day no longer weakens a card
  (since 26.08), and before 25.07.5 a late FSRS review counts days up to today.
  The last one was a fault in the version on `main`, too.
- The phone keeps the old way: AnkiDroid's interface gives no memory state.
- Compared with Anki 26.05 to 26.11: single answers, equal but for a day's rounding
  on long intervals; about 8,900 sessions of random deck trees; 10 to 14 days
  offline and one sync against daily Anki. Siblings can fall on other days, because
  Anki picks among equally due cards by chance (`f10fa60`).

## 2026-12-23 — an audit by another model

- The owner had GPT 6.3 Astra audit the code. All 15 findings could be
  reproduced and were fixed.
- Both converters had agreed on wrong answers: a test that only compares two
  ports of the same rule says nothing about the rule. Choice answers now have
  expected values written by hand.
- Deleting and updating packs touch files and settings, which cannot change
  together. The settings record how far an update got, and the next start ends
  it one way or the other.
- The add-on keeps the same kind of record for late reviews, because Anki saves
  the moved card, the answer and the corrected date separately.
- Fixed in `cb62c51`. A second audit on 2026-12-24, one reader for syncing and one
  for the rest, found 20 more (`87c422a`): above all reviews that were not at the
  server yet and got lost when a full download replaced the collection.

## 2026-12-24 — the Kindle may sync by itself

- The first real-device trial, then the question whether a phone that only gives
  two days of cards makes the project pointless. The owner wants every way
  offered: Anki on a computer or NAS first, a direct login as well, with its
  risk said openly. This changes the earlier rule never to connect to AnkiWeb.
- Kindlearnki writes the sync itself in Lua. Its changelog lists what that cost:
  reviews reported as sent that were empty, a full sync asked for again and
  again. Ranki and AnkINK carry Anki's engine. We do that, too, since the
  collection on the server is all the owner has.
- Anki's library builds unchanged for a Kindle as one static file of 20 MB. So
  the engine can speak the add-on's protocol, and the plugin hardly changed.
- Two things of our own: only images that cards show are fetched, and a
  collection is never uploaded whole.
- The first login from the owner's Kindle failed: Wi-Fi was up without a default
  route, because usage statistics of the Kindle's own software had filled `/var`.
  Neither our code nor AnkiWeb was at fault.
- The owner's password is a generated one, too long for the Kindle's keyboard. So
  the browser page got an Anki tab: log in, choose decks, sync, disconnect
  (`1e3f9ad`), and pair with an Anki elsewhere (`d33ca3c`).

## 2026-12-24 — first real syncs, and what they showed

- The owner's account, 1,536 cards and 194 images, came in 13 minutes, with no sign
  of progress and no guard against the Kindle falling asleep. Both were added
  (`d098122`).
- The time went into `convert.js`, 95 ms a card, twice for each; Anki itself took
  1 ms. Each card is now read once: 100 cards in 5 s instead of 19 (`44351ed`). A
  build with hardware floating point gained nothing.
- 179 of those cards hold formulas, shown as LaTeX source until then. They are now
  written in plain characters with raised and lowered marks (`8db0190`).
- Three cards rated on the Kindle, with the owner's OK, reached AnkiWeb and from
  there a second Anki.
- Big imported packs stood still for 5 s at every tenth rating, because the states
  of untouched cards were written each time; now 0.02 s (`75ddd3c`).
- Add-on and container were tried on the owner's Mac, Windows PC and NAS with
  made-up decks. On a Chinese Windows the add-on's window did not open, and the
  add-on could not be updated (`b61c7d3`).

## 2026-12-24 — the screens again, and the limits of the project

- The owner found the browser page ugly and too long. It was redrawn so that each
  tab fits a phone's screen (`78a72d3`).
- A review of the Kindle's screens, the add-on's window and the phone app gave seven
  points; the owner chose six (`77a0c13`). The worst: closing a card could lead out
  of Kindle Anki, and a silent computer was waited for for 3 minutes.
- Firmware for two small ESP32 boards was built and ran on a real FoloToy AI
  Passport. Then the owner learned that it always needs an Anki on a NAS, computer
  or phone, since Anki's engine (20 MB) does not fit, and put it aside. It is kept
  on the branch `esp32-firmware`.
- Other places for Anki were looked at: Kobo, watches, HarmonyOS, desk displays, a
  web page. Most have a project already. What sets this one apart is studying for
  exams in peace: choice cards with explanations, offline, on e-ink, with the
  results back in Anki. A web page to study in was considered and dropped.
- The owner asked for study screens that look designed. From a drawing of before and
  after they chose full-screen pages where the options themselves are tapped
  (`c0d6c9f`).
- On the owner's Kindle the answer of some cards was below the fold, because their
  backs repeat the question. The answer page now leaves that out (`4aa0b9d`): 110 of
  the 1,536 synced cards. Synced cards get no choice of front and back on the Kindle,
  since the template in Anki already decides that.
- The owner asked whether the plugin can update itself, and chose the ways: a website
  on their own domain, GitHub through a mirror, GitHub, or a file downloaded by hand.
  Three of eleven known mirrors answered that day, so each release names the ones
  to use. As mirrors are strangers, releases are signed. A website drawn here
  (`67f1974`) was taken out again: somebody else makes it.
- The owner asked for AI services to choose from, with the models fetched by a tap. The
  Kindle asks for the list, as the services do not answer a page from elsewhere. While
  at it: services whose address has a version of its own (GLM, Doubao, Gemini) had never
  worked, and `temperature` and `max_tokens` made newer models refuse.
- The owner found KOReader's Pinyin keyboard hard to use and asked for the nine keys of
  their remote-control project. Its word list was taken over; the search was written anew
  for the Kindle, with whole sentences and a choice of syllables, which the remote lacks.
- The owner wanted the downloads on the website itself, hosted for nothing at Cloudflare,
  and the updates from there, as their remote-control project does it.
- The first look for an update from the owner's Kindle failed although the website was
  up. Wi-Fi and Chinese sites were fine; of our site's two Cloudflare addresses one
  hardly answered. Trying again did not help, as KOReader took the same one each time;
  going through the addresses did.
- The owner wants to know how many people use it. The plugin was not made to report
  anything; the website counts downloads and update checks, and its footer says so.
