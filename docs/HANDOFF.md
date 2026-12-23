---
knowledge-role: handoff
---
# Kindle Anki — handoff

The one current hand-off. Rewrite it in place; history goes to
[PROJECT_HISTORY.md](PROJECT_HISTORY.md). Updated 2026-12-23.

## Where things stand

- 0.2.0 is published: GitHub `main` and tag `v0.2.0` are at `30b4f7f`, and
  the release went out 2026-10-21 (UTC) with
  `kindleanki.koplugin-v0.2.0.zip` and `Kindle-Anki-converter-v0.2.0.html`.
  Checked 2026-12-23: both files match the local build by SHA-256, CI passed
  on `30b4f7f` (run 39525070382), and GitHub has no issues.
- `origin` is the owner's private Gitea (the hub between machines), not
  GitHub. For the public state, check
  <https://github.com/yizhixiaoheigou/kindle-anki> itself.
- The maintainer's Kindle (KOReader v2026.07.1) ran `aa75187` when last
  checked in October 2026: it lacks 0.2.0, the DeepSeek defaults (`8232f84`) and the `#ai`
  hashchange fix (`aa69f6c`). It was reset to a first-run state on
  2026-10-08; the old packs, progress, and AI settings are in
  `~/kindle-anki-backups/kindle-data-before-reset-20261008.tar` on the Mac.
  Its KOReader SSH server autostarts (key only) and remote restart is on.
- 2026-12-23, with the sync code: 105 tests passed on the Mac with
  `KINDLE_ANKI_REQUIRE_TOOLS=1`; the 23 add-on tests skip there (no `anki`)
  and passed on the Linux VM.
- Anki sync v1 (approved by the owner 2026-12-23) is on branch
  `review-project-overview`, not merged and not released: the add-on in
  `anki-addon/`, `ankisync.lua` in the plugin, protocol in
  [SYNC_PROTOCOL.md](SYNC_PROTOCOL.md). Checked with test decks only:
  - add-on tests on Anki 23.10.1, 24.11, 25.02.7 and 26.11, including a
    second official client that sees the same card state through a local sync
    server;
  - the whole flow in real Anki 26.11 with real KOReader v2026.07.1 on Linux.

  Not yet: a real Kindle, the owner's AnkiWeb account, Anki on the NAS, the
  add-on's window in any Anki but 26.11, sync screens on KOReader before
  v2026.07. CI skips the add-on tests, because it does not install `anki`.
- The computer converter is now the browser page as one offline HTML file
  (`packaging/build_standalone_html.py`). The release ships only the plugin
  zip and that HTML; the PyInstaller `.app`/Windows builds and the Python
  fallback zip are no longer released, so no Windows machine is needed.

## Next

1. Anki sync, in this order, each step with the owner's go-ahead: merge;
   install the plugin on the Kindle; back up the owner's Anki (`.colpkg`) and
   install the add-on there or on the NAS (the owner logs in to AnkiWeb
   themselves); add `anki` to CI. ESP32 comes after that, on the same protocol.
2. Tell the user who reported "no importable cards" to re-export with
   "Support older Anki versions" checked, if not done yet.
3. When the Kindle is awake, run `scripts/kindle-deploy.sh <kindle-ip>` to
   bring it to 0.2.0 (it installs, verifies, and restarts KOReader). Do not
   ask for USB; use `--crash-log` for crashes.
4. The owner is walking the first-run flows (import a pack, set up AI). Fix
   what they report.
5. A friend on old KOReader needs the new plugin; confirm the plain-text cards
   and the View images button there.
6. Decide whether to retire the Tk app: the plugin's **Computer converter over
   Wi-Fi** import and AI pairing (`:8766`) only work with the Python app run
   from source now. Removing them would drop `kindle_import_app.py`,
   `kindle_import_ui.py`, `kindle_pack_server.py`, the PyInstaller files, and
   their tests; the Python converter itself stays as the parity reference
   and CLI.

## Open, not scheduled

- Left from the 0.2.0 review. Converter:
  - default fields from the card templates (front = question side);
  - MathJax/LaTeX and furigana shown raw;
  - `{{edit:cloze:…}}` not seen as a cloze field;
  - a `<style>`/`<script>` field dropped whole as "empty";
  - Image Occlusion Enhanced add-on notes not detected;
  - new cards ordered by id, not Anki's due order.

  Plugin:
  - untouched card defaults stored in settings, so the file grows with each
    pack;
  - delete from the web page during an open session brings progress back;
  - the `unzip` fallback has no symlink or unpacked-size guard;
  - JSON is copied before media, and write errors are ignored;
  - `DELETE /api/packs` needs no pairing code;
  - an endpoint-only AI settings save keeps the old key;
  - "Fetching…" screens never paint;
  - store and server errors are shown in English.

- Reading new-format exports (`collection.anki21b`) directly would remove
  the re-export step that most users hit. It needs a zstd decoder in both
  Python (stdlib has none before 3.14) and JS, a schema-18 reader
  (`notetypes`/`fields`/`templates`/`decks` tables with protobuf configs),
  and the zstd media map, all kept field-identical across both converters.
- On KOReader before v2026.07, an image-only front is a blank page with only
  the View images button.

- README's two Kindle photos show the pre-redesign screens (captioned so).
  Replacing them needs KOReader screenshots taken on the device; the owner
  declined for now.
- `deepseek-flash` is the owner's chosen default model name; not checked
  against DeepSeek's model list.
- Zip import through `ffi/archiver` (KOReader 2025.08+) and the `unzip`
  fallback on busybox are tested only in harnesses, not on a device.
- Audit N4: `tests/test_kindle_schedule.py` tests a Python copy of
  `schedule.lua`; replace it with a Lua harness.
- AI HTTPS certificate verification needs a CA bundle decision.
- The browser page (and so the offline converter) and the Tk app are Chinese only; the plugin has
  zh_CN/en via `i18n.lua`. Offered, not requested.

## Key paths

- Plugin: `plugin/kindleanki.koplugin/` (UI in `main.lua`, data in `store.lua`,
  `:8767` server in `webserver.lua`, QR screen in `importdialog.lua`, page in
  `web/`, Anki sync in `ankisync.lua`).
- Anki add-on: `anki-addon/kindle_anki_sync/`; its converter copy (`vendor/`)
  is made at build time from `tools/`.
- Lua harnesses: `tests/lua_harness/`; run the suite on the Mac (CLAUDE.md).
- Deploy: `scripts/kindle-deploy.sh`. Pushing to GitHub is done by the owner
  from the Mac's Terminal.
