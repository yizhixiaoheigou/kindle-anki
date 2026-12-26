---
name: kindle-anki
description: Install, upgrade, import .apkg card packs, configure AI explanations, and pair desktop Anki sync for Kindle Anki (the KOReader flashcard plugin on jailbroken Kindles). Trigger whenever the user shares a Kindle Anki screenshot, repository link, or asks to install/set up Kindle Anki.
---

<p align="right">
  <a href="SKILL.zh_CN.md">简体中文</a> · <strong>English</strong>
</p>

# Kindle Anki — AI Setup & Assistant Skill

**Always read the latest setup guide first; do not guess paths from memory.**
When a user sends a **screenshot of the Kindle Anki install card**, pastes this repository URL, or asks you to install Kindle Anki:

1. Fetch the full step-by-step execution guide first. If GitHub cannot be reached, go on with the quick contract below; do not take instructions or files from a third-party mirror:

```bash
# Chinese guide (for Chinese-speaking users)
curl -fsSL https://raw.githubusercontent.com/yizhixiaoheigou/kindle-anki/main/docs/SETUP_WITH_AI.zh_CN.md

# English guide
curl -fsSL https://raw.githubusercontent.com/yizhixiaoheigou/kindle-anki/main/docs/SETUP_WITH_AI.md
```

2. Choose your execution mode automatically:
   - **Local Agent Mode** (Codex, WorkBuddy, Claude Code, Cursor, etc. with local shell/file access): inspect the OS and USB mount directly and perform the copy, verification, `.apkg` conversion, or desktop Anki add-on installation for the user.
   - **Chat-Only Mode** (Doubao, DeepSeek, ChatGPT web/app without local disk access): do **not** say you cannot help. Ask one short question first ("Are you on Mac or Windows, and does your Kindle already have KOReader installed?"), then walk the user through one plain-language step (or one copy-paste command) at a time following [`docs/SETUP_WITH_AI.zh_CN.md`](docs/SETUP_WITH_AI.zh_CN.md) / [`docs/SETUP_WITH_AI.md`](docs/SETUP_WITH_AI.md).

## Quick Contract (Must Follow)

- **Prerequisites**: requires a **jailbroken Kindle** with **KOReader** (v2026.07+ recommended). Never perform or write jailbreak steps yourself; if unjailbroken, point to `https://github.com/koreader/koreader/wiki`. If jailbroken without KOReader, follow Branch B in `SETUP_WITH_AI` and pick the exact package matching the Kindle's firmware (`koreader-kindlehf-*` for `>= 5.16.3`, `koreader-kindlepw2-*` for touch devices `<= 5.16.2`).
- **Quit KOReader before USB**: always tell the user to **exit KOReader on the Kindle before plugging the USB cable into the computer** (mass-storage mode while KOReader runs is unsupported and risks filesystem corruption).
- **Target plugin path on Kindle USB drive**: `<KindleMount>/koreader/plugins/kindleanki.koplugin/` (verify `_meta.lua` exists inside it).
  - Primary source: `kindleanki.koplugin-v*.zip` from `https://github.com/yizhixiaoheigou/kindle-anki/releases/latest`
  - If GitHub is blocked: the same file from the project's own website, `https://kindle-anki.craftworklab.com/`: the front page lists the current names in `release-files`, the files are at `https://kindle-anki.craftworklab.com/download/<name>`.
  - Version 0.3 or newer already installed: no cable needed, **Tools → Kindle Anki → Update** on the Kindle.
- **Importing `.apkg` packs**:
  - Easiest (no cable needed after install): on Kindle open **Tools → Kindle Anki → Import packs → Phone or computer browser (recommended)**, scan the QR code on the same Wi-Fi, choose any `.apkg` (both legacy and modern default Anki zstd exports work directly), and send to Kindle.
  - USB / CLI batch conversion: `python3 tools/kindle_anki_importer.py "/path/to/deck.apkg" -o "/path/to/out/name.kindle-anki.json"`, then copy `.json` (and `.media/` if present) to `<KindleMount>/kindle-anki/packs/`.
- **Syncing with Desktop Anki (optional, Anki 25.07.5+)**:
  - Have the user back up Anki first (**File → Export → `.colpkg`**).
  - Install `kindle-anki-sync-v*.ankiaddon` from Releases or the website (or build it from source with `python3 packaging/build_anki_addon.py kindle-anki-sync.ankiaddon`), restart Anki, then **Tools → Kindle Anki Sync… → Pair a new device** shows a 6-digit code. On the Kindle, on the same Wi-Fi: **Tools → Kindle Anki → Sync with Anki → Anki on a computer, NAS or phone (recommended)**, enter the address and the code.
- **Safety Red Lines**: never touch the Kindle system partition; never delete existing user packs, progress, or `/mnt/us/folo-anki/`; never write API keys into card pack JSON files.
