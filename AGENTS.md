<p align="right">
  <a href="AGENTS.zh_CN.md">简体中文</a> · <strong>English</strong>
</p>

# Kindle Anki — agent notes

Standalone KOReader plugin, `.apkg` converter, Anki sync add-on, Android app, and a sync engine for the Kindle. Not official Anki. No ESP32 firmware here: it is on the unpublished branch `esp32-firmware` and comes into `main` only if the owner decides so.

## Product boundary

- A browser (phone/computer) or the desktop computer converts `.apkg`. The plugin never unpacks Anki files; it only accepts finished packs.
- Imported packs keep their progress on the Kindle only.
- Anki sync by default goes through the official Anki app or AnkiDroid: our add-on
  (`anki-addon/`) runs inside Anki, our app (`android/`) uses AnkiDroid's public
  interface. Both give cards to paired devices on the LAN (`:8768`) and enter
  their reviews with Anki's own scheduler. Anki and AnkiDroid talk to AnkiWeb.
- The owner's decision of 2026-12-24: the Kindle may also log in to AnkiWeb, or
  to a sync server of the owner's own, by itself. AnkiWeb's terms allow only
  Anki, AnkiMobile, AnkiDroid, and AnkiUniversal, so:
  - it stays the second choice, called unofficial, and the risk to the account
    is named before a name or password is asked for;
  - only `kindle-engine/` does it, with Anki's own unchanged engine, and it says
    who it is; never imitate an official client or work around a block;
  - it never uploads a whole collection over the server's, and never saves the
    password;
  - tests use Anki's own sync server on this machine, never AnkiWeb.
- Between syncs the Kindle schedules synced decks itself, with Anki's algorithm
  and options. It hands back what was answered and when; Anki enters that by date,
  and Anki's result is final.
- The device protocol (`docs/SYNC_PROTOCOL.md`) is not Kindle-specific. Cards are
  rendered on the Anki side, and the way without scheduling on the device stays,
  so small devices can use it.
- Never write API keys into pack JSON. Keys live in KOReader plugin settings.
- LAN pack server (`:8766`) and the Kindle-side browser page (`:8767`) are for
  home Wi-Fi only. Packs need no password there; AI settings and everything about
  Anki sync need the 4-digit pairing code.
- Dual-read legacy `/mnt/us/folo-anki/` and `foloanki.koplugin`. Do not auto-delete them. Do not rewrite existing pack JSON.

## Validation

```bash
python3 -m unittest discover -s tests -p 'test_kindle_*.py'
```

Do not add `tools/anki_importer.py` or `tools/folo_*.py`.

## Docs

English `.md` plus Simplified Chinese `.zh_CN.md`. Keep both aligned.
Exception: `docs/HANDOFF.md` (the one current hand-off) and
`docs/PROJECT_HISTORY.md` (the milestone history) are English only, so there
is never a second copy of the current state. Read the hand-off before starting work.

## Red lines

Do not `git push`, create a new public GitHub repository, publish a Release, or delete user data without the repository owner's approval.
