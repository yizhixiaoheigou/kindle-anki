<p align="right">
  <a href="CLAUDE.zh_CN.md">简体中文</a> · <strong>English</strong>
</p>

# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Product boundaries, red lines, and doc rules live in [`AGENTS.md`](./AGENTS.md) — read it first. This file adds commands and architecture only.

## Current state

[`docs/HANDOFF.md`](docs/HANDOFF.md) says what is released, merged, installed and tried, and what comes next; [`docs/PROJECT_HISTORY.md`](docs/PROJECT_HISTORY.md) how it came about. Two things to know at once: `origin` is the owner's private Gitea, not GitHub, and everything about Anki sync is newer than the public release 0.2.0.

## Commands

```bash
# All host tests (same as CI, which runs Python 3.11–3.13)
python3 -m unittest discover -s tests -p 'test_kindle_*.py'

# One file / one test
python3 -m unittest tests.test_kindle_schedule_lua
python3 -m unittest tests.test_kindle_cards.KindlePackTests.test_round_trip_and_rebuild_deck_card_ids

# Python converter (stdlib + Tk; run from source, no longer released as an app)
python3 tools/kindle_import_app.py
python3 tools/kindle_anki_importer.py --help   # CLI converter

# The released computer converter: web/ as one offline HTML file
python3 packaging/build_standalone_html.py dist/release/Kindle-Anki-converter.html
./packaging/make_release_zips.sh 0.3.1          # plugin zip, that HTML, and the Anki add-on into dist/release/
python3 scripts/assemble-site.py 0.3.1          # the website (site/) with those files, ready to upload, into dist/site/
python3 packaging/build_anki_addon.py kindle-anki-sync.ankiaddon   # the add-on alone

# The Android app (JDK 17+, ANDROID_HOME with platform 36)
cd android && ./gradlew testDebugUnitTest lintDebug assembleDebug

# The sync engine for the Kindle (rustup, zig, protoc; see the script)
scripts/build-kindle-engine.sh kindle    # → dist/kindle-anki-engine-kindle
scripts/build-kindle-engine.sh linux && KINDLE_ANKI_ENGINE=$PWD/dist/kindle-anki-engine-linux python3 -m unittest tests.test_kindle_engine

# Install the plugin on a Kindle over Wi-Fi (KOReader's SSH server, key login)
scripts/kindle-deploy.sh <kindle-ip>              # then Exit → Restart KOReader
scripts/kindle-deploy.sh <kindle-ip> --crash-log  # tail of koreader/crash.log
scripts/kindle-deploy.sh <kindle-ip> --rollback   # restore the previous install
scripts/kindle-deploy.sh <kindle-ip> --enable-restart  # once per Kindle: installs then restart KOReader by themselves
```

- The deploy script needs a public key in `koreader/settings/SSH/authorized_keys` on the Kindle, and KOReader's SSH server running (Tools → More tools → SSH server, with "Start SSH server with KOReader"). It verifies every file by MD5 after the swap. Remote restart only works on a Kindle with the `/mnt/us/kindle-anki/dev-remote-restart` marker (`--enable-restart`); the plugin then restarts KOReader through its own menu path when the script creates `/tmp/kindle-anki-restart`, so settings and progress are saved first.
- The UI tests import `tkinter` at module level, so use a Python that has Tcl/Tk.
- `test_kindle_web_converter.py` needs `node`. The `test_kindle_*_lua.py` files need `lua`/`luajit` (the web server one also needs luasocket). Each **skips silently** when its tool is missing, so a green run without them has not covered the browser converter or the plugin's Lua. Set `KINDLE_ANKI_REQUIRE_TOOLS=1` to make a missing tool fail instead; CI sets it and installs Lua 5.4, luasocket, and node.
- `test_kindle_anki_addon.py` needs the `anki` package (use a private venv, not the system Python) and skips without it, in CI too: `KINDLE_ANKI_REQUIRE_TOOLS` does not cover it, `KINDLE_ANKI_REQUIRE_ANKI=1` does.
- The maintainer's Linux VM has no `tkinter` or `lua`. Run the full suite on the Mac with `mac-run python3 -m unittest discover -s tests -p 'test_kindle_*.py'`, which has Tk, `lua`, and `node`, so nothing skips.
- CI fails if `tools/anki_importer.py` or `tools/folo_*.py` exists.
- `requirements-dev.txt` (PyInstaller, Pillow) is for packaging only. Build steps are in `packaging/README.md`. `.venv`/`.venv-x86_64` are macOS build venvs.

## Architecture

There are six parts. The first three share one contract, the **pack format** (`docs/PACK_FORMAT.md`): `name.kindle-anki.json` + sibling `name.kindle-anki.media/`, zipped as `name.kindle-anki.zip`.

1. **Python converter (`tools/`, Python stdlib).** `kindle_apkg.py` reads the `.apkg` SQLite collection, in both the older and Anki's default export format (zstd, decoded by our own `kindle_zstd.py`). `kindle_math.py` turns LaTeX formulas into HTML with plain characters before a card's text is read. `kindle_anki_importer.py` maps notes to cards: Basic-style notes become `short_answer`, notes with `||` option fields become `choice`, and cloze notes (model `type` 1) become one `short_answer` per cloze number. It also has `inspect_apkg`, which drives field mapping. `kindle_cards.py` defines the canonical pack schema (`FORMAT_NAME = "kindle-anki"`). `kindle_bundle.py` writes the JSON, media, and zip, and strips `ai.api_key`. `kindle_import_app.py` is the Tk window, with visual tokens in `kindle_import_ui.py`. It also runs `kindle_pack_server.py`, the LAN server on `:8766` that the plugin pulls from, and handles AI-settings pairing with a 4-digit code. Test modules add `tools/` to `sys.path` and import modules by bare name.

2. **Browser converter (`plugin/kindleanki.koplugin/web/*.js`).** This is a JS port of the Python pipeline. It is served by the plugin, runs in the phone or computer browser, and uploads a finished pack. `packaging/build_standalone_html.py` also inlines it into one offline HTML file, the released computer converter; there `KINDLE_ANKI_STANDALONE` (or a `file://` URL) makes `app.js` skip every `/api` call and only download the zip. The page is written in Chinese and `web/lang.js` has the English for each text; a new text needs both (a test does the matching). The Kindle decides the language, the browser does for the offline file. `test_kindle_web_converter.py` runs both converters on the same synthetic `.apkg` and requires field-identical packs, zip layouts, and inspect reports. **Any change to the conversion logic must be made in both Python and JS.**

3. **KOReader plugin (`plugin/kindleanki.koplugin/`, Lua, AGPL).**
   - `main.lua` holds the menu (Tools → Kindle Anki), the review UI for both card families, the imports (USB, `:8766` pull, browser page), and AI settings.
   - `screens.lua` draws the plugin's own full-screen pages, `Card` and `Page` (library, a pack's decks, the end of a round). `main.lua` says what is on them; lists for choosing and small windows are still KOReader's own.
   - `store.lua` handles pack and progress persistence under `/mnt/us/kindle-anki/{packs,ai}`, and dual-reads legacy `/mnt/us/folo-anki/`.
   - `schedule.lua` is our own FSRS-6 with Anki's default weights, in whole days. Again repeats at the end of the round, and is due after 10 min in a later one. The formulas are in `fsrs.lua`, shared with synced decks. `run_schedule.lua` compares it with answers recorded from Anki.
   - `ai.lua` talks to the AI service directly, with bounded history and card images as base64, in the OpenAI or the Anthropic format; the address in the settings tells which. It also asks for the list of models. `aisettings.lua` is the setup on the Kindle and behind the page's AI tab, `aiproviders.lua` the services with their addresses.
   - `webserver.lua` is the unauthenticated `:8767` server. It serves `web/` plus `/api/info`, `/api/packs` (GET/POST/DELETE), `/api/ai-settings`, and `/api/anki`; the last two need the pairing code.
   - `updater.lua` finds, checks and installs new versions (`updatescreen.lua` is its menu). Sources: our website, GitHub through mirrors, GitHub, or a zip from the reader (also `POST /api/update`). Nothing is installed without the signature of the release key: `signature.lua` checks it, `updatekey.lua` holds the public half, `packaging/sign_release.py` signs. Never weaken this: mirrors are strangers and KOReader does not verify HTTPS.
   - `ankipage.lua` answers the page's Anki tab. It runs the same functions of `main.lua` as a tap does, with a `page` object that hears how it goes: a change to a sync screen has to keep both ways working.
   - `choosefile.lua` is KOReader's file picker with a tap that chooses; use it, not `PathChooser`.
   - `ninekey.lua` turns digits into Chinese words, `ninekeyboard.lua` is the nine-key keyboard below our own text fields (through `inputtext_class`; nothing in KOReader is changed). It searches `ninekey/words.txt` as text; `packaging/build_ninekey_words.py` makes that file.
   - `i18n.lua` is the bundled zh_CN catalog.

   The plugin never parses `.apkg`. It only accepts finished packs.

4. **Anki sync (`anki-addon/kindle_anki_sync/`, Python, AGPL, and the plugin's `ankisync.lua`).** The contract is `docs/SYNC_PROTOCOL.md`.
   - `engine.py` and `wholedeck.py` are the only files that touch the collection. `wholedeck.py` reads the state of every card and the deck options for a device that schedules by itself; `engine.py` renders cards (reusing `convert_card` from `kindle_anki_importer.py`), enters reviews through Anki's scheduler, and keeps a ledger of review uids.
   - `service.py` sets the order of a sync, `server.py` is the `:8768` HTTP server with pairing, and `gui.py` is the Anki menu and dialog. Only `gui.py` imports `aqt`.
   - `anki-server/` is a container with the official desktop Anki and the add-on, for a NAS. The root `.dockerignore` lists the files its build may see: a new file the add-on needs from `tools/` is covered, one from elsewhere is not.
   - `ankisync.lua` keeps the decks and `outbox.jsonl` under `/mnt/us/kindle-anki/sync`. A review leaves the outbox only after Anki has answered for it. From the add-on it gets whole decks (`all-<id>.json`), from the phone app only the coming days (`deck-<id>.json`); both ways must keep working.
   - Whole decks: `ankischedule.lua` is one card's four outcomes (FSRS and SM-2), `ankideck.lua` picks today's cards (limits, siblings, order) and replays the outbox over the last snapshot, `cardstore.lua` keeps the texts. Anki's result is final and replaces the state at every sync. `run_anki_schedule.lua` compares with answers and days recorded from Anki, `run_anki_whole.lua` runs against the real add-on.

5. **Android app (`android/`, Java without libraries, AGPL).** The same protocol served from AnkiDroid on the phone, through its public interface.
   - `Sync.java` is the counterpart of `engine.py`, `AnkiDroid.java` the only file that knows AnkiDroid's interface. `android/README.md` lists AnkiDroid's quirks.
   - It has no conversion rules of its own: the build copies `web/convert.js` from the plugin and runs it in a hidden WebView. That can be Chrome 52 on Android 7, so keep newer syntax out of `convert.js`. `AndroidCardsTests` in `test_kindle_anki_addon.py` requires the same cards as the add-on.
   - **A change to the protocol or to the review rules must be made in the add-on, in the app, and in `kindle-engine/`.**

6. **Sync engine (`kindle-engine/`, Rust, AGPL).** A program for the Kindle, for owners without Anki elsewhere: Anki's own Rust library, unchanged and pinned in `Cargo.toml`, behind the same protocol on `127.0.0.1:8769`. `ankiengine.lua` starts it for a sync and ends it; `ankisync.lua` cannot tell it from the add-on.
   - `engine.rs` mirrors `engine.py`, `whole.rs` mirrors `wholedeck.py`, `service.rs` mirrors `service.py`. Cards are converted by `web/convert.js` and the app's `cards.js` in QuickJS. `calls.rs` calls Anki by number: check the numbers when the version changes (a test does).
   - `tests/test_kindle_engine.py` runs it against Anki's own sync server and requires the same collection as the add-on produces. It needs `KINDLE_ANKI_ENGINE=<linux build>` and skips without it.
   - Rules for AnkiWeb are in `AGENTS.md`. `kindle-engine/README.md` has the design.

Plugin tests are mostly **static contract checks**: `test_kindle_plugin.py` asserts that specific strings and tokens appear in the Lua sources. When you rename a UI string, i18n key, or code idiom, update those assertions on purpose. Runtime Lua coverage comes from the harnesses in `tests/lua_harness/` (web server, card screens and navigation, pack validation and summaries, zip guards, study day, AI requests), which stub KOReader modules and are driven by the `test_kindle_*_lua.py` files.
