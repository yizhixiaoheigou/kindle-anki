---
knowledge-role: handoff
---
# Kindle Anki — handoff

The one current hand-off. Rewrite it in place; history goes to
[PROJECT_HISTORY.md](PROJECT_HISTORY.md). Updated 2026-12-24.

## Where things stand

- 0.2.0 is published: GitHub `main` and tag `v0.2.0` are at `30b4f7f`, and
  the release went out 2026-10-21 (UTC) with
  `kindleanki.koplugin-v0.2.0.zip` and `Kindle-Anki-converter-v0.2.0.html`.
  Checked 2026-12-23: both files match the local build by SHA-256, CI passed
  on `30b4f7f` (run 39525070382), and GitHub has no issues.
- `origin` is the owner's private Gitea (the hub between machines), not
  GitHub. For the public state, check
  <https://github.com/yizhixiaoheigou/kindle-anki> itself.
- The maintainer's Kindle (600×800, firmware 5.16.2.1.1, KOReader v2026.07.1)
  got the current code on 2026-12-24 over Wi-Fi from the MacBook. It loads
  without errors and moved the two AI chats to their new folders. Its SSH host
  key changed, so the Mac's `known_hosts` entry is outdated. Another plugin
  opens a dashboard when KOReader starts.
  - Reviews sent back, 2026-12-24, with the owner's OK: three new cards rated
    Again on that Kindle, then **Sync now**. AnkiWeb took them: in the
    engine's collection they have the server's update number and nothing is
    left to send. All 1,536 cards were fetched again in about 5 minutes (13
    with the old engine). A second, empty Anki on the Mac then downloaded the
    account and had the three reviews, with their times.
  - First real login to AnkiWeb and first sync 2026-12-24, by the owner: 1,536
    cards and 194 images in 13 minutes, no errors. The engine was at full CPU,
    1 to 2 minutes for each 200 cards.
  - Nothing kept that Kindle awake: KOReader skips its own restart of the
    ten-minute timer while charging. `keep_awake` in `main.lua` now pauses
    KOReader's timer and restarts the Kindle's every 4 minutes. That call was
    tried there during the sync, plugged in: three times, each back to 599 s.
    With the progress bar and smaller steps on Gitea `main` and on the Kindle
    since 2026-12-24 (`d098122`), and used for the sync above.
  - Where the engine's time went, timed on that Kindle with made-up cards:
    Anki renders a card in 1 ms, `convert.js` took 95 ms, and every card went
    through it twice. Now only cards with pictures do, and `convert.js` reads
    a side once: 100 cards in 5 s instead of 19. A build with hardware floating
    point and `opt-level` 3 gained nothing. The
    changed conversion makes every synced card come once more; the old texts can
    be studied until then.
  - 179 of the owner's 1,536 cards hold formulas. `tools/kindle_math.py` and its
    port in `convert.js` now write them in plain characters with the marks for
    raised and lowered text. All 1,026 of theirs are understood; a few of their
    cards lost the `\(` in Anki itself and stay as they are.
  - The faster engine and the formulas are on Gitea `main` (`8db0190`) and on the
    Kindle since 2026-12-24.
  - Measured on it: a synced deck of 10,000 cards opens in 0.12 s and takes 20
    ratings in under 0.1 s. Two imported packs with 8,361 cards took 5 s to list
    and 5.4 s for each save of the progress; now 0.3 s and 0.02 s, with
    `fastjson.lua` and without the states of cards never touched.
- Since 2026-12-23 Gitea `main` also has the following, approved by the owner.
  None of it is on GitHub or released.
- Anki sync v1 (`1e96157`): the add-on in `anki-addon/`,
  `ankisync.lua` in the plugin, protocol in [SYNC_PROTOCOL.md](SYNC_PROTOCOL.md).
- Built after v1:
  - safer pack imports and readable errors; a new Anki address without
    pairing again;
  - **Undo rating**; updating a pack keeps the progress of its cards; both
    converters read Anki's default export (own zstd decoders);
  - the add-on takes reviews in any order, and refuses them when the
    collection was emptied;
  - `anki-server/`: the official Anki with the add-on in a container, for a
    NAS ([ANKI_ON_NAS.md](ANKI_ON_NAS.md));
  - `android/`: the app that syncs the Kindle with AnkiDroid
    ([ANDROID.md](ANDROID.md)).
- Checked, with made-up decks only:
  - full suite on the Mac with `KINDLE_ANKI_REQUIRE_TOOLS=1`: 142 tests, OK
    (the 29 add-on tests skip there and passed on the Linux VM);
  - add-on tests on Anki 23.10.1, 24.11, 25.02.7 and 26.11;
  - default and older exports of one deck from the same four Anki versions:
    identical packs from both converters;
  - real KOReader v2026.07.1 on Linux with real Chrome: import, study, undo,
    then a new version of the pack with the confirm question;
  - the Android app with AnkiDroid 2.25.3 on emulated Android 7, 14 and 16:
    first run, pairing, sync, pictures (14 and 16), answers while someone
    studies in AnkiDroid, after a restart and in deep sleep (14 or 16),
    20,000 cards (14), and the plugin's own `ankisync.lua` as the client (14);
  - the container on the Linux VM: login, download, pairing and a review that
    a second client then sees, against a local sync server (Debian 12 base);
    first start, sync out of order, clean stop on the Debian 13 base, on
    Intel and in an ARM virtual machine on the Mac. It used
    the host's network, because published ports do not work for any container
    on that VM.
- Late reviews checked 2026-12-23 with a shifted clock (libfaketime): the same
  answers given daily in Anki, or on the Kindle and synced on day 3, leave the
  same intervals, due dates and history, with SM-2 and FSRS. That found three
  faults, fixed in `373bcbc`: a card
  buried in Anki got too long an interval, late reviews buried cards today, and
  reviews were entered although AnkiWeb asked for a full sync, where choosing
  "Download" loses them. A review Anki could not take yet no longer brings its
  card back on the Kindle.
- Merged to Gitea `main` 2026-12-23 with the owner's OK: what they picked from
  a list of improvements. (1) Raised, lowered and emphasised text, as
  `front_marks`/`back_marks` in packs and synced cards. (2) FSRS for imported
  packs, a missed card again in the same round, reviews shuffled by the day.
  (3) Text size and "Never show this card again" (`action: "suspend"` in the
  protocol). A dictionary on a held word was built and taken out again: the
  owner does not want it.
  Checked: both converters on 18,000 random texts, no difference; FSRS on
  1,620 answers against Anki 26.11, 0.17% apart at most; add-on tests on
  Anki 23.10.1, 25.02.7 and 26.11; suspending through AnkiDroid 2.25.3 on
  emulated Android 14; the screens in KOReader's Linux build; full suite on the
  Mac. Not on a real Kindle.
- Merged to Gitea `main` 2026-12-23 with the owner's OK: whole decks on the
  Kindle. The add-on sends every card's state and the deck options
  (`wholedeck.py`), the Kindle schedules with Anki's algorithm for as long as it
  is offline, and Anki enters the reviews by date and has the last word. Texts
  are fetched separately (`/v1/cards`). With it: a missed card at the end of a
  round no longer comes back at once, and sub/superscripts in answer options.
  - The add-on now needs Anki 25.07.5: only since then is the time of the last
    review kept on the card, and late FSRS reviews come out right.
  - Anki changed two FSRS details in 26.08; the add-on tells the Kindle which
    rules hold, and a test asks Anki itself.
  - Checked: single answers against Anki 26.05, 26.08, 26.09.5 and 26.11, equal
    but for a day's rounding on long intervals; about 8,900 study sessions of
    random deck trees against 26.11; offline for 10 to 14 days and one sync
    against daily Anki, same cards and results, except that Anki picks among
    equally due cards by chance, so siblings can fall on other days; KOReader's
    Linux build with 936 cards; 20,000 cards on the VM (deck opens in 20 ms,
    30 MB); add-on tests on the four versions; full suite on the Mac; Android
    build.
  - Not checked: a real Kindle, above all speed and memory with a big deck; a
    real AnkiWeb account; Anki 25.07.5 to 25.09, which have no library on PyPI.
  - Not followed: review order other than Anki's default, FSRS "easy days" and
    load balancing, filtered decks.
  - Anki saves each review to disk by itself, 33 ms on the VM. The Kindle waits
    180 seconds and one more per review.
- Merged to Gitea `main` 2026-12-23 with the owner's OK: fixes for the 15 faults
  an audit by another model found (GPT 6.3 Astra; each was reproduced
  first, and each has a test now).
  - Sync: an emptied collection swallowed reviews when only the deck Default was
    chosen; pairing with another Anki kept the old decks; a crash during a
    late review left a wrong due date; a text from before an edit could be
    graded; subdecks each spent their parent's limit; a learning step near
    4:00 moved to the next day; a refused review was later reported as entered.
  - Packs: the browser page could delete another pack of the same file name;
    image questions were matched by their (empty) text; numbers in `||`
    options were read as texts, and a missing image moved the answer; a
    session went on after its pack was deleted; deleting and updating were not
    safe against a power cut; Chinese pack names shared one AI chat folder; an
    export contained images of an earlier one; undo copied the whole deck.
  - `store.lua` renames the AI chat folders of packs once, on the first start.
    A folder two packs shared stays, unused.
  - Checked: full suite on the Mac, add-on tests on Anki 26.05 and 26.11,
    Android build, offline simulations against 26.11, and the deletion during a
    session in KOReader's Linux build. Not on a real Kindle.
- Merged to Gitea `main` 2026-12-24 with the owner's OK: the Kindle syncs without
  Anki elsewhere (`kindle-engine/`), decided by the owner 2026-12-24 after a look at
  Ranki, AnkINK, Kindlearnki and AnkiPaper. Rules in AGENTS.md, design in
  `kindle-engine/README.md`.
  - The browser page has an Anki tab for it since 2026-12-24 (`ankipage.lua`),
    because the owner's password is a generated one: log in, choose decks, sync,
    disconnect. Checked in KOReader's Linux build at 600×800 with the engine,
    Anki's own sync server and real Chrome: wrong code, wrong password, empty
    account, cancelling on the Kindle, a sync refused while a card is open, and
    the reviews on the server. On `main` and on the owner's Kindle since
    2026-12-24 (loads without errors); not used there by hand yet.
  - The page can also connect to an Anki on a computer, NAS or phone (pairing,
    new address). Checked the same way against the add-on's server. On `main` and
    the owner's Kindle since 2026-12-24; not used there by hand yet.
  - Checked: 11 tests against Anki's own sync server, among them the same
    collection as the add-on after late reviews with SM-2 and FSRS, and the
    plugin with the engine end to end; the engine on the owner's Kindle with 5,003
    made-up cards (login 5 s, a sync 7 to 10 s, 21 MB of memory), an `https`
    server accepted and an expired certificate refused; the screens in
    KOReader's Linux build.
  - Not checked: the real AnkiWeb, on purpose; the plugin's part on a real
    Kindle; firmware with hard-float (5.16.3 and later).
  - The first logins to AnkiWeb, tried on the owner's Kindle on 2026-12-24, ended
    with `ankiweb_unreachable`: Wi-Fi was up, but without a default route
    (`cmState` CONNECTED_LOCAL). The firmware could not store the result of its
    internet check, because `/var` (64 MB in memory) was full of 621
    `/var/tmp/fm-out-*` files, usage statistics of the Kindle's own software.
    With those deleted and Wi-Fi switched off and on, the Kindle reaches AnkiWeb.
    New ones still appear, so it can come back; USB networking was not the cause.
  - To release: `dist/kindle-anki-engine-kindle`, then
    `packaging/make_release_zips.sh` packs it as its own zip.
- Merged to Gitea `main` 2026-12-24 with the owner's OK: fixes for the 20 faults a
  second audit found (GPT 6.3 Astra, one for syncing, one for the rest). Each was
  reproduced, and nearly all have a test that fails with the old code.
  - Engine: reviews not at the server yet survive a collection that is replaced by
    a full download, and a crash; the account cannot be changed while there are
    any; a failed first login leaves nothing; it refuses another protocol. The
    add-on finishes interrupted late reviews before its first AnkiWeb sync.
  - A deck's `media` changes only when a picture that a card asked for did, and
    the Kindle then asks for all its cards with images again.
  - Kindle: one sync at a time, whoever asks; a full disk is said; the page
    cannot disconnect on outdated numbers; the pairing code is sent in a header;
    AnkiWeb's address as "own server" is refused, because it skips the notice.
  - Packs: a damaged new version is rolled back, and a pack imported over a
    damaged one keeps progress only for the same cards.
  - Formulas: none names an option or a position; `(x - y)/z`, `2(³√x)`,
    `overline(A + B)` and `vec(AB)` keep what they mean; nesting and length are
    limited; `convert.js` knows all of HTML's named characters.
  - Typed answers are compared in `typedanswer.lua`, brackets included.
  - The changed conversion makes every synced card come once more.
  - Checked: full suite on the Mac, add-on tests on Anki 26.11, 17 engine tests, a
    folder of the engine before continued by the new one, the offline page in
    real Chrome. Engine and plugin are on the owner's Kindle since 2026-12-24
    (files verified, KOReader restarted without errors); no sync was run there
    with them yet.
- Known limit, phone app only: AnkiDroid does not tell other apps a card's
  memory state, so the phone stays on the coming two days, 500 cards per deck.
- Known limit, phone app only: AnkiDroid takes no date, so in the same trial
  about three in four cards came due later than they should, by 2 days in the
  median and 8 at most. Sync daily there.
- Known limit, phone app only: a card learned offline that Anki wants back the next day shows
  up on the Kindle only after a sync.
- Known limit: with every card in the deck Default and AnkiDroid's study
  screen open during a sync, AnkiDroid can still refuse. The app stops after
  two cards; the reviews stay on the Kindle until the next sync.
- Checked 2026-12-24 with made-up decks, Anki's own sync server in place of
  AnkiWeb, and KOReader's Linux build as the Kindle:
  - Anki 26.11 for Mac (macOS 27.3, Apple silicon): the add-on installed from
    its file, its window, login, pairing, pictures, reviews both ways, Anki
    closed and opened again, and hidden for four minutes;
  - `anki-server/` built and run on the owner's NAS (fnOS, x86-64, Docker 28.5)
    by the guide's steps: window over VNC, download, pairing, reviews to the
    sync server, a restart and a crash. Port 8768 is another service's there
    (`jidian-shaiti`), so it used 8778. Debian's own server was too slow from
    there; `compose.yaml` now offers mirrors. The service is stopped; its
    folder `docker-自建/kindle-anki` on vol3, without data, and the image remain;
  - the owner's Kindle reaches both over Wi-Fi (`/v1/info` only).
  - Found and fixed: after a disconnect or a change to another Anki without a
    restart of KOReader, `cardstore.lua` could keep the old index in memory
    ("0 cards"), when the new one was exactly as long.
- Checked the same way, same day: Anki 26.11 on the owner's Windows 11 (Chinese),
  unpacked from the `.msi` and run without a desktop login. Install, update
  and removal of the add-on, its window, login, pairing, pictures, reviews both
  ways, Anki closed and opened again. Faults found and fixed, all in the add-on:
  - its window did not open on a Chinese Windows: `lan_ip` ran the Mac's
    `ipconfig getifaddr`, and Anki could not decode what Windows' own said;
  - it could not be updated or removed, because `reviews.db` was open: now
    closed on Anki's hooks for that, and opened again after an update;
  - a port in use by another program went unnoticed there.
  Windows' firewall lets nothing in until the owner answers its question with
  Allow; the window and the README say so. That question was not seen in the
  test, so the way from a device through that firewall is not checked.
- Not checked: a sync of a real Kindle with a computer or the NAS; the
  firewalls of Windows (above) and of the Mac; a real Android phone, and AnkiDroid
  from Google Play with its hidden folder; reviews sent back to the owner's
  AnkiWeb account; sync screens on KOReader before v2026.07. CI skips the add-on tests, because it does not
  install `anki`, and does not build the app.
- The computer converter is now the browser page as one offline HTML file
  (`packaging/build_standalone_html.py`). The release ships only the plugin
  zip and that HTML; the PyInstaller `.app`/Windows builds and the Python
  fallback zip are no longer released, so no Windows machine is needed.

## Next

1. Each step needs the owner's go-ahead: install the plugin
   on the Kindle; try one way to sync on real devices (the phone app, or the
   owner's Anki backed up as `.colpkg` and `anki-server/` on the NAS: fnOS,
   x86-64; the owner logs in to AnkiWeb themselves).
2. For a release, also with the owner's go-ahead: create the Android signing
   key and keep it in two places outside the repository (every later version
   needs the same key); publish the container image (`packaging/README.md`),
   then drop `--build` from ANKI_ON_NAS; upload the add-on to AnkiWeb with
   `anki-addon/README.md` as its text; raise the plugin's version. In CI, add
   `anki` and the app's build. ESP32 comes after that, on the same protocol.
3. Later ideas, in the order given to the owner: words looked up
   while reading become cards; find the computer without typing its
   address; tables; page-turn buttons. Design
   and write them here; other projects are reference only (owner's rule).
4. When the Kindle is awake, run `scripts/kindle-deploy.sh <kindle-ip>` to
   bring it to the current code (it installs, verifies, and restarts KOReader). Do not
   ask for USB; use `--crash-log` for crashes.
5. The owner is walking the first-run flows (import a pack, set up AI). Fix
   what they report.
6. A friend on old KOReader needs the new plugin; confirm the plain-text cards
   and the View images button there.
7. Decide whether to retire the Tk app: the plugin's **Computer converter over
   Wi-Fi** import and AI pairing (`:8766`) only work with the Python app run
   from source now. Removing them would drop `kindle_import_app.py`,
   `kindle_import_ui.py`, `kindle_pack_server.py`, the PyInstaller files, and
   their tests; the Python converter itself stays as the parity reference
   and CLI.

## Open, not scheduled

- The browser page was redrawn on 2026-12-24 (one note type open at a time,
  labels beside fields, the send button always in reach). Tried in Chrome
  against KOReader on Linux; on the owner's Kindle since that day, not used
  there by hand yet.
- UX review of the Kindle's screens, the add-on's window and the phone app,
  finished 2026-12-24 on simulated devices. Fixed: slips that left Kindle Anki,
  the long wait for a silent computer, options shown twice, long questions above
  the answer, typing answers, the add-on's device names and start error. Left:
  the library's subtitle does not name sync, and Sync now sits among the decks;
  the number of new cards is typed on a letter keyboard; deleting a pack on the
  Kindle does not say it is final. The phone app keeps the pairing date only.
- Cloze markup in an ordinary note is kept as it is, as Anki does, instead of
  dropping the card. `kindle-engine` has `convert.js` built in: the program on
  a Kindle does this only after it is built and installed again.
- Left from the 0.2.0 review. Converter:
  - default fields from the card templates (front = question side);
  - furigana shown raw; of LaTeX, `\ce{}` (chemistry) without lowered digits;
  - `{{edit:cloze:…}}` not seen as a cloze field;
  - a `<style>`/`<script>` field dropped whole as "empty";
  - Image Occlusion Enhanced add-on notes not detected;
  - new cards ordered by id, not Anki's due order.

  Plugin:
  - `DELETE /api/packs` needs no pairing code;
  - an endpoint-only AI settings save keeps the old key.

- On KOReader before v2026.07, an image-only front is a blank page with only
  the View images button.

- README's two Kindle photos show the pre-redesign screens (captioned so).
  Replacing them needs KOReader screenshots taken on the device; the owner
  declined for now.
- `deepseek-flash` is the owner's chosen default model name; not checked
  against DeepSeek's model list.
- Zip import through `ffi/archiver` (KOReader 2025.08+) and the `unzip`
  fallback on busybox are tested only in harnesses, not on a device.
- AI HTTPS certificate verification needs a CA bundle decision.
- The browser page (and so the offline converter) and the Tk app are Chinese only; the plugin has
  zh_CN/en via `i18n.lua`. Offered, not requested.

- The plugin's screens can be seen without a Kindle: KOReader's Linux build
  runs under Xvfb with `EMULATE_READER_W/H/DPI` set to a Kindle's screen. The
  owner's Linux VM keeps such a setup in `~/.cache/kindle-anki-dev/ui-harness`.

## Key paths

- Plugin: `plugin/kindleanki.koplugin/` (UI in `main.lua`, data in `store.lua`,
  `:8767` server in `webserver.lua`, QR screen in `importdialog.lua`, page in
  `web/`, Anki sync in `ankisync.lua`, whole decks in `ankideck.lua`,
  `ankischedule.lua` and `cardstore.lua`).
- Anki add-on: `anki-addon/kindle_anki_sync/`; its converter copy (`vendor/`)
  is made at build time from `tools/`.
- Android app: `android/` (`Sync.java`, `AnkiDroid.java`); its converter copy
  is made at build time from `plugin/kindleanki.koplugin/web/convert.js`.
- Anki container: `anki-server/` (`compose.yaml`, `Dockerfile`, `start.sh`);
  the root `.dockerignore` belongs to it.
- Real exports used as test files: `tests/fixtures/`.
- Lua harnesses: `tests/lua_harness/`; run the suite on the Mac (CLAUDE.md).
- Deploy: `scripts/kindle-deploy.sh`. Pushing to GitHub is done by the owner
  from the Mac's Terminal.
