<p align="right">
  <a href="AGENTS.zh_CN.md">简体中文</a> · <strong>English</strong>
</p>

# Kindle Anki — agent notes

Standalone KOReader plugin, `.apkg` converter, and Anki sync add-on. Not ESP32 firmware. Not AnkiWeb.

## Product boundary

- A browser (phone/computer) or the desktop computer converts `.apkg`. The plugin never unpacks Anki files; it only accepts finished packs.
- Imported packs keep their progress on the Kindle only.
- Anki sync goes through the official Anki app: our add-on (`anki-addon/`)
  runs inside it, gives cards to paired devices on the LAN (`:8768`), and
  enters their reviews with Anki's own scheduler. Anki itself talks to AnkiWeb.
- Never talk to AnkiWeb from the plugin, firmware, or any program of ours, and
  never ask for an AnkiWeb login: its terms allow only Anki, AnkiMobile,
  AnkiDroid, and AnkiUniversal.
- The device protocol (`docs/SYNC_PROTOCOL.md`) is not Kindle-specific; keep
  scheduling and card rendering in the add-on so small devices can use it.
- Never write API keys into pack JSON. Keys live in KOReader plugin settings.
- LAN pack server (`:8766`) and the Kindle-side browser-import page
  (`:8767`) are unauthenticated home-Wi-Fi only.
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
