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
- Anki sync v1 (approved by the owner 2026-12-23) is on Gitea `main`
  (`1e96157`), not on GitHub and not released: the add-on in `anki-addon/`,
  `ankisync.lua` in the plugin, protocol in [SYNC_PROTOCOL.md](SYNC_PROTOCOL.md).
- On branch `review-project-overview`, waiting for the owner's go-ahead to
  merge:
  - safer pack imports and readable errors; a new Anki address without
    pairing again; one review Anki fails on no longer blocks the rest;
  - **Undo rating**;
  - updating a pack keeps the progress of its cards;
  - both converters read Anki's default export (own zstd decoders);
  - `anki-server/`: the official Anki with the add-on in a container, for a
    NAS ([ANKI_ON_NAS.md](ANKI_ON_NAS.md)).
- Checked, with made-up decks only:
  - full suite on the Mac with `KINDLE_ANKI_REQUIRE_TOOLS=1`: 137 tests, OK
    (the 24 add-on tests skip there and passed on the Linux VM);
  - add-on tests on Anki 23.10.1, 24.11, 25.02.7 and 26.11;
  - default and older exports of one deck from the same four Anki versions:
    identical packs from both converters;
  - real KOReader v2026.07.1 on Linux with real Chrome: import, study, undo,
    then a new version of the pack with the confirm question;
  - the container on the Linux VM against a local sync server: login,
    download, pairing, a review that a second client then sees, clean stop,
    update without pairing again. It used the host's network, because
    published ports do not work for any container on that VM.
- Not checked: a real Kindle, the owner's AnkiWeb account, the container on
  the NAS itself or on ARM, the add-on's window in any Anki but 26.11, sync
  screens on KOReader before v2026.07. CI skips the add-on tests, because it
  does not install `anki`.
- The computer converter is now the browser page as one offline HTML file
  (`packaging/build_standalone_html.py`). The release ships only the plugin
  zip and that HTML; the PyInstaller `.app`/Windows builds and the Python
  fallback zip are no longer released, so no Windows machine is needed.

## Next

1. Anki sync, in this order, each step with the owner's go-ahead: merge the
   branch; install the plugin on the Kindle; back up the owner's Anki
   (`.colpkg`) and start `anki-server/` on the NAS (fnOS, x86-64; the owner
   logs in to AnkiWeb themselves); add `anki` to CI. ESP32 comes after that,
   on the same protocol.
2. Later ideas, in the order given to the owner: formulas; find the computer
   without typing its address; bold text and tables; page-turn buttons. Design
   and write them here; other projects are reference only (owner's rule).
3. When the Kindle is awake, run `scripts/kindle-deploy.sh <kindle-ip>` to
   bring it to the current code (it installs, verifies, and restarts KOReader). Do not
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
- Anki container: `anki-server/` (`compose.yaml`, `Dockerfile`, `start.sh`);
  the root `.dockerignore` belongs to it.
- Real exports used as test files: `tests/fixtures/`.
- Lua harnesses: `tests/lua_harness/`; run the suite on the Mac (CLAUDE.md).
- Deploy: `scripts/kindle-deploy.sh`. Pushing to GitHub is done by the owner
  from the Mac's Terminal.
