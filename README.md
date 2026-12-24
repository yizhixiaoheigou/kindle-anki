<p align="right">
  <a href="README.zh_CN.md">简体中文</a> · <strong>English</strong>
</p>

[![Host tests](https://github.com/yizhixiaoheigou/kindle-anki/actions/workflows/ci.yml/badge.svg)](https://github.com/yizhixiaoheigou/kindle-anki/actions/workflows/ci.yml)

# Kindle Anki

Kindle Anki is a KOReader plugin that studies Anki `.apkg` decks (short-answer,
choice, and cloze, with images) on a jailbroken Kindle. Scan a QR code on the Kindle
with your phone, pick the `.apkg` in the page that opens, and the converted
pack lands on the Kindle. Progress on imported packs stays on the Kindle.

Already using Anki or AnkiDroid? The Kindle can study your own decks and hand
the reviews back ([Sync with your own Anki](#sync-with-your-own-anki)).

**Not official Anki. Connects to AnkiWeb itself only if you choose to. Not an Amazon product. Not an
official KOReader plugin.**

## Screenshots

The page the Kindle opens on your phone: pick the fields, check the Kindle
preview, send. The **AI** tab comes pre-filled for DeepSeek.

<p align="center">
  <img src="screenshots/web-import.jpg" width="32%" alt="Browser page: choosing front and back fields with a Kindle preview">
  <img src="screenshots/web-ai.jpg" width="32%" alt="Browser page: AI settings with DeepSeek filled in">
</p>

On the Kindle (photos of an earlier version of the study screens):

<p align="center">
  <img src="screenshots/kindle-study.jpg" width="32%" alt="Studying a poem card on the Kindle">
  <img src="screenshots/kindle-ai.jpg" width="32%" alt="AI explanation on the Kindle">
</p>

## Who this is for

- A jailbroken Kindle running [KOReader](https://github.com/koreader/koreader), the open-source reading system for Kindle.
- Anki decks you already have as `.apkg` — export them from desktop [Anki](https://apps.ankiweb.net/) (choice, cloze, and image cards included).

This tool does not include or provide any jailbreaking methods; jailbreaking
is your own decision and your own risk.

## Requirements

- Jailbroken Kindle with KOReader. v2026.07 or newer shows card images inline;
  older builds show cards as plain text with a **View images** button.
- A phone or computer with a browser. Nothing to install.
- Kindle and phone on the same **home** Wi-Fi, or a USB cable and the
  offline converter (below).

## Install the plugin

> Confused by tutorials? Give [SETUP_WITH_AI.md](docs/SETUP_WITH_AI.md) to any
> AI assistant, plug the Kindle into the computer over USB, and let it do the
> rest.

Unzip so `kindleanki.koplugin/` is a folder. Copy it to
`/mnt/us/koreader/plugins/kindleanki.koplugin/`. If upgrading from
`foloanki.koplugin`, delete the old folder. Eject. **Fully quit KOReader and
reopen.** The plugin is under **Tools → Kindle Anki**.

Details: [docs/USER_GUIDE.md](docs/USER_GUIDE.md). Old paths:
[docs/MIGRATION.md](docs/MIGRATION.md).

## Import packs

**Tools → Kindle Anki → Import packs** offers three ways:

- **Phone or computer browser (recommended).** The Kindle shows a QR code and
  its address (`http://<kindle-ip>:8767`). Scan it with the phone camera, pick
  the `.apkg`, tap **正面** / **背面** on the fields you want while a Kindle
  preview shows the first note, and tap **发送到 Kindle**. The
  conversion runs inside the browser; the Kindle never unpacks Anki files.
  Scanned with WeChat or another in-app browser, the page explains how to
  switch to the real browser. Its **卡包** tab lists and deletes packs on the
  Kindle.
- **A file already on this Kindle.** Copy a `.kindle-anki.zip` over USB and
  pick it. Without Wi-Fi, make the zip with the offline converter below.
- **Computer converter over Wi-Fi.** For developers only: it needs the
  Python converter run from source (below). Keep its window open and enter
  the IP it shows. Port 8766 has **no password** and is for home Wi-Fi only.

The page closes by itself after 30 minutes without visits.

### Without Wi-Fi: the offline converter

`Kindle-Anki-converter-v<version>.html` from the release is the same import
page as one offline file. Double-click it on macOS, Windows, or Linux; it
opens in the browser, installs nothing, and sends nothing anywhere. Pick the
`.apkg`, choose the fields, tap **转换并下载 .zip**, and copy the zip onto the
Kindle over USB. When the computer and the Kindle share a Wi-Fi, opening the
Kindle's own address in the computer browser is simpler: it sends the pack
straight to the Kindle.

Developers can still run the Python converter from source:
`python3 tools/kindle_import_app.py` (Python 3 with Tcl/Tk), or
`desktop/Kindle-Anki-Import.command` / `.bat`. It also serves port 8766 for
**Computer converter over Wi-Fi**.

## Sync with your own Anki

New and not released yet.

Best is something on your home Wi-Fi that holds your cards. Pick one; the Kindle
side is the same for all:

| You have | Use |
|---|---|
| An Android phone with AnkiDroid | The Kindle Anki app on the phone: [docs/ANDROID.md](docs/ANDROID.md). No computer needed. |
| A Mac, Windows or Linux computer | The add-on in Anki, below |
| A NAS or another machine that is always on | Anki in a container: [docs/ANKI_ON_NAS.md](docs/ANKI_ON_NAS.md) |
| Only an iPhone | A computer or NAS, with AnkiWeb in between: Anki on the iPhone lets no other app in |

On a computer, with Anki 25.07.5 or newer:

1. Back up: **File → Export**, format `.colpkg`. Then double-click the
   `.ankiaddon` file (`python3 packaging/build_anki_addon.py
   kindle-anki-sync.ankiaddon` makes it) and restart Anki.
2. In Anki: **Tools → Kindle Anki Sync… → Pair a new device**.
3. On the Kindle: **Tools → Kindle Anki → Sync with Anki**. Enter the address
   and code Anki shows, then choose decks.

The first sync brings all cards of those decks. After that study offline as
long as you like: the Kindle schedules them as your Anki would, with FSRS or
SM-2. When you sync again, Anki enters each review on its own day, has the last
word on the schedule, and syncs to AnkiWeb itself, so
your phone is up to date after its next sync. This way the Kindle never sees your AnkiWeb
login. Details: [docs/USER_GUIDE.md](docs/USER_GUIDE.md#5-sync-with-your-own-anki).

### Without Anki on another machine

The Kindle can also sync by itself, with a sync server of your own or with
AnkiWeb. It needs one more file: `kindle-anki-engine`, which contains Anki's own
engine, in `kindle-anki/engine/` on the Kindle
([how](docs/USER_GUIDE.md#sync-without-anki-elsewhere)). A long password can be
pasted on the Kindle's browser page, from a phone or computer.

> **AnkiWeb's [terms](https://ankiweb.net/account/terms) do not allow this.** They
> name Anki, AnkiMobile, AnkiDroid and AnkiUniversal as the only programs that may
> connect. Your account may be suspended or deleted, and this may stop working
> at any time. Keep a backup, and prefer the ways above.

## Study

**Tools → Kindle Anki → Open packs** lists your packs with what is left to
study today. A deck screen shows today's reviews and new cards; **Start
studying**, missed cards, starred cards, and browse-all carry their counts.
The first open asks for the daily new-card count (1–999). On a card, **Show
back** puts the answer under the question, and the four ratings sit in one
row with the next interval on each. A missed card comes back at the end of the
round and keeps part of its interval; imported packs are scheduled with FSRS,
the algorithm of today's Anki. The menu icon has the text size and **Never
show this card again**.
A round ends with a summary and offers the missed cards.
The menu has **Language / 语言** (Simplified Chinese or English).

## Optional AI

AI explanations use one set of settings saved on the Kindle; a pack's own AI
fields are ignored. Set them up from **Tools → Kindle Anki → AI settings**,
in one of three ways:

- **Phone or computer browser (recommended).** The Kindle shows a QR code and
  a 4-digit pairing code. Scan it, fill in endpoint, model, and API key on the
  page's **AI** tab, enter the code, and save. DeepSeek's endpoint and model
  are filled in until you set your own, so a DeepSeek user only pastes a key.
- **Computer converter over Wi-Fi.** With the Python converter run from
  source: paste the config into its **AI settings**, then enter the
  computer's IP and its pairing code on the Kindle.
- **Type it on the Kindle.**

Requests go straight to `/v1/chat/completions`; card images are sent along as
base64. Thinking tags are hidden, not disabled. Pack JSON never carries keys.
Plain `http://` endpoints send the key unencrypted — prefer `https://`.

## Versus KAnki / anki.koplugin

This tool **converts existing `.apkg`** decks (choice, cloze, images) in a phone or
computer browser, or with the offline converter page, and reviews them in KOReader.
It can also study the decks of your own Anki and hand the reviews back.

## Development

```bash
python3 -m unittest discover -s tests -p 'test_kindle_*.py'
```

The plugin tests need `lua` with luasocket, and the browser-converter tests
need `node`; without them those tests skip. `KINDLE_ANKI_REQUIRE_TOOLS=1`
makes them fail instead (CI sets it). `scripts/kindle-deploy.sh <kindle-ip>`
installs the plugin on a Kindle over KOReader's SSH server, no USB needed.

## All documents

| For | Document |
|---|---|
| Using it | [User guide](docs/USER_GUIDE.md) · [Set up with an AI's help](docs/SETUP_WITH_AI.md) · [Moving from the old plugin](docs/MIGRATION.md) |
| Syncing without a computer | [Android phone](docs/ANDROID.md) · [NAS](docs/ANKI_ON_NAS.md) |
| Safety | [What is open on your Wi-Fi, and where keys are kept](SECURITY.md) |
| Changes | [Changelog](CHANGELOG.md) |
| Building something with it | [Pack format](docs/PACK_FORMAT.md) · [Sync protocol, for other devices too](docs/SYNC_PROTOCOL.md) |
| Working on it | [Contributing](CONTRIBUTING.md) · [Packaging](packaging/README.md) · [Add-on](anki-addon/README.md) · [Android app](android/README.md) · [Sync engine](kindle-engine/README.md) |

## License

MIT. Copyright (c) 2026 yizhixiaoheigou. The KOReader plugin
(`plugin/kindleanki.koplugin/`), the Anki add-on (`anki-addon/`), the Android
app (`android/`) and the sync engine (`kindle-engine/`) are licensed
AGPL-3.0-or-later. Third-party code and trademark notes:
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
