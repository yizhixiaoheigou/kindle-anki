---
knowledge-role: handoff
---
# Kindle Anki — handoff

The one current hand-off: what holds now and what comes next. Rewrite it in
place; how things came about goes to [PROJECT_HISTORY.md](PROJECT_HISTORY.md),
what users notice to [CHANGELOG.md](../CHANGELOG.md). Updated 2026-12-25.

## Where things stand

| | State |
|---|---|
| GitHub (public) | 0.2.0, tag `v0.2.0` at `30b4f7f`, released 2026-10-21 (UTC): plugin zip and offline converter HTML. Everything above 0.2.0 in the changelog is missing there, all of Anki sync included |
| Gitea `main` (`origin`, private hub) | all work since 0.2.0, with the website (`site/`), icon, README and phone page another AI redrew on 2026-12-25, and the nine-key keyboard (`3333403`) |
| Nine-key Pinyin keyboard | merged and on the Kindle 2026-12-25; typing, picking a word and the switch to English and back tried there. Finding words takes 1–5 ms per key on average, 14 ms at most. It does not learn words |
| The owner's Kindle (600×800, firmware 5.16.2.1.1, KOReader v2026.07.1) | plugin 0.3.1 since 2026-12-25, installed from the signed zip with *A plugin file already on this Kindle*; engine 0.3.0, the same program. No sync with the new engine yet, the first one fetches every card again |
| AI setup with services, Get models and the Anthropic format; "AI explain" offers an explanation at one tap or an own question | merged and on the owner's Kindle; there the list of services and the two choices were opened, no question was sent to a real service yet |
| Updates on the Kindle | merged and on the owner's Kindle. From the owner's line one of Cloudflare's two addresses for our site gives 50–98 KB/s, the other about 1 KB/s or nothing, and KOReader takes the same one again and again: 0.3.0 saw 0.3.1 but could not download it in about ten tries. 0.3.1 goes through the addresses, leaves slow ones and continues broken downloads; there *Check for updates* answered at once both times, and its `updater.lua`, run by itself, fetched plugin (38 s) and engine (89 s). Signature check, install and restart worked with the file. Download and install in one go are still untried on a real Kindle: the next version will show it |
| Website (`site/`) | drawn by another AI; since 2026-12-25 it also hosts the downloads and the updates, at the owner's wish. `scripts/assemble-site.py` puts it together. Online at <https://kindle-anki.craftworklab.com> and <https://kindle-anki.pages.dev> with 0.3.1; every file checked, as a browser gets it. `no-transform` in `site/_headers` keeps Cloudflare's statistics script out. Built after that, not online yet: visits counted on the front page, and tapped downloads and Kindles' update checks counted by `site/_worker.js` (tried with wrangler on the owner's Mac); it needs the D1 database first, see `packaging/README.md` |
| Release 0.3.1 | on the website since 2026-12-25, not on GitHub: signed files and the website with them in `$DEVDATA_ROOT/kindle-anki/release-0.3.1/`, text for GitHub in `packaging/release-0.3.1.md`. Built from `e458d01`; the engine's program and the Android app are those of 0.3.0. Later changes to the plugin, converters, engine, add-on or app need a new build. The signed app installs and opens on emulated Android 14; no sync was tried with this build |
| Keys | the update key and the Android key are outside the repository, in `~/.config/kindle-anki-release/` on the owner's VM and MacBook |
| The owner's Mac, Windows PC, NAS | no add-on installed; the NAS has a stopped trial container with an older add-on and no data |
| ESP32 firmware | put aside by the owner on 2026-12-24, on the local branch `esp32-firmware` only; its own hand-off is there |

`origin` is not GitHub: for the public state look at
<https://github.com/yizhixiaoheigou/kindle-anki>. The owner pushes to GitHub
from the Mac's Terminal.

## What has been tried where

| Way to sync | Made-up decks | For real |
|---|---|---|
| Kindle logs in to AnkiWeb (`kindle-engine/`) | Anki's own sync server | the owner's Kindle and account: 1,536 cards fetched, three reviews reached AnkiWeb and a second Anki |
| Add-on in Anki (`anki-addon/`) | Anki 26.11 on Mac and Windows 11, KOReader's Linux build as the Kindle | not yet with a real Kindle |
| Container on a NAS (`anki-server/`) | the owner's NAS (fnOS, x86-64), an ARM virtual machine | not yet with a real Kindle |
| Phone app (`android/`) | AnkiDroid 2.25.3 on emulated Android 7, 14 and 16 | not yet on a phone |

Also not checked:

- the way through Windows' firewall, which asks the owner once;
- AnkiDroid from Google Play, whose folder is hidden;
- the engine on firmware 5.16.3 and later (hard-float);
- a whole round on the new study screens on a real Kindle: the deck lists, cards and
  answers were opened there, nothing was rated. The end of a round, undo and the
  five-way button ran only on KOReader's Linux builds (v2026.07.1, v2024.11);
- updates on a real Kindle or on KOReader before v2026.07; the whole way ran on
  KOReader's Linux build with a made-up release, and downloads over HTTPS from
  GitHub and three mirrors with somebody else's public file;
- sync screens on KOReader before v2026.07;
- the browser page's Anki tab on the owner's Kindle, by hand;
- Anki 25.07.5 to 25.09, which have no library on PyPI.

CI runs on GitHub only. It skips the add-on tests (no `anki` there) and does not
build the app or the engine.

## Next

Each step needs the owner's go-ahead. Proposed to them on 2026-12-24, no answer
yet: prepare the next release first.

1. **Release 0.3.1.** It is on the website. With the owner's yes:
   push to GitHub and publish the release with `packaging/release-0.3.1.md` and the
   same files, with a date in the changelog. README describes it already, so it goes
   to GitHub together with the files; GitHub's one-line description needs sync in it too.
   Later: publish the container image, then drop `--build` from ANKI_ON_NAS; upload the
   add-on to AnkiWeb with `anki-addon/README.md` as its text; add `anki` and the app's
   build to CI.
2. **One real sync** of the Kindle with the add-on on a computer or the NAS. The
   owner logs in to AnkiWeb themselves; back up as `.colpkg` first.
3. **A friend on an old KOReader** needs the new plugin; confirm the plain-text
   cards and the View images button there.
4. **Retire the Tk app?** The plugin's *Computer converter over Wi-Fi* and AI
   pairing (`:8766`) work only with the Python app run from source. Removing
   them drops `kindle_import_app.py`, `kindle_import_ui.py`,
   `kindle_pack_server.py`, the PyInstaller files and their tests. The Python
   converter stays as parity reference and CLI. `kindle_import_server.py`, an older
   web window, is used by nothing already.

Later ideas: Kobo and Android e-readers (KOReader runs there; the paths under
`/mnt/us` are fixed in the code, and the engine needs its own build); words looked
up while reading become cards; find the computer without typing its address;
tables; page-turn buttons.

Decided against, do not propose again without a new reason: a dictionary on a held
word; a web page to study in (AnkiDroid, AnkiMobile and AnkiWeb already serve
those people).

## Known limits

- **Phone app:** AnkiDroid tells other apps no memory state and takes no date. So
  the Kindle gets the coming two days, 500 cards per deck, and late reviews
  count for the day of the sync: in a trial three in four cards came due later
  than they should, by 2 days in the median and 8 at most. Sync daily there.
- **Phone app:** with every card in the deck Default and AnkiDroid's study screen
  open, AnkiDroid can refuse. The app stops after two cards; the reviews wait.
- **Whole decks** do not follow review orders other than Anki's default, FSRS
  "easy days", load balancing, and filtered decks.
- **Kindle offline although Wi-Fi is on:** its firmware fills `/var` with
  `/var/tmp/fm-out-*` files and then sets no default route. Deleting them and
  switching Wi-Fi off and on helped on the owner's Kindle; it can come back.
- **KOReader before v2026.07:** an image-only front is a blank page with the View
  images button.

## Open, not scheduled

- Converter: default fields from the card templates; furigana shown raw; `\ce{}`
  without lowered digits; `{{edit:cloze:…}}` not seen as a cloze field; a
  `<style>`/`<script>` field dropped whole as "empty"; notes of the Image Occlusion
  Enhanced add-on not detected; new cards in the order of their id, not Anki's.
- Plugin: `DELETE /api/packs` needs no pairing code; HTTPS certificates of AI servers are not verified
  (needs a CA bundle).
- Screens the owner left out: the library's subtitle does not name sync, and Sync
  now sits among the decks; the number of new cards is typed on a letter
  keyboard; deleting a pack on the Kindle does not say it is final.
- Tested only in harnesses: zip import through `ffi/archiver` and busybox `unzip`.
- AI services: the addresses and the refusal of a wrong key were checked against the
  real ones (Gemini could not be reached), answers only against a pretended service.
  GLM and Doubao may have no list of models; then the name is typed.
- The Tk app is in Chinese only, and so are the few words the converters put into
  cards: （图片缺失） for a missing image, （图2） for an option's image.
- Nothing uses `screenshots/kindle-*.jpg`, `web-*.jpg` and `converter-*.jpg` any
  more: old designs, to delete with the owner's OK.

## Working on it

- Commands and architecture: [CLAUDE.md](../CLAUDE.md). Rules: [AGENTS.md](../AGENTS.md).
- Install on the owner's Kindle with `scripts/kindle-deploy.sh <kindle-ip>` from the
  Mac, over Wi-Fi; do not ask for USB. Rating a card there changes the owner's
  real schedule: ask each time.
- See the plugin's screens without a Kindle: KOReader's Linux build under Xvfb,
  with `EMULATE_READER_W/H/DPI` set to a Kindle's screen. The owner's VM has it in
  `~/.cache/kindle-anki-dev/ui-harness`.
- Copies made at build time, never edit them: the add-on's `vendor/` (from
  `tools/`), the app's `convert.js` (from the plugin's `web/`).
- Real exports for tests: `tests/fixtures/`. Lua harnesses: `tests/lua_harness/`.
