<p align="right">
  <a href="README.zh_CN.md">简体中文</a> · <strong>English</strong>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/hero-en-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="assets/readme/hero-en-light.png">
    <img src="assets/readme/hero-en-light.png" width="100%" alt="Kindle Anki — Study your Anki cards calmly on e-ink. Every review goes back to Anki.">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/yizhixiaoheigou/kindle-anki/actions/workflows/ci.yml"><img src="https://github.com/yizhixiaoheigou/kindle-anki/actions/workflows/ci.yml/badge.svg" alt="Host tests"></a>
  <a href="https://github.com/yizhixiaoheigou/kindle-anki/releases"><img src="https://img.shields.io/github/v/release/yizhixiaoheigou/kindle-anki?style=flat&color=214cb0&labelColor=191917" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/platform-Kindle%20(KOReader)-191917?style=flat&labelColor=57544e" alt="Platform: Kindle KOReader">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT%20%2F%20AGPL--3.0-191917?style=flat&labelColor=57544e" alt="License: MIT / AGPL-3.0"></a>
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#get-cards-onto-the-kindle">Sync &amp; Import</a> ·
  <a href="docs/SETUP_WITH_AI.md">Set up with AI</a> ·
  <a href="docs/USER_GUIDE.md">User Guide</a> ·
  <a href="SECURITY.md">Privacy &amp; Ports</a>
</p>

---

Study your Anki cards on a Kindle: e-ink, quiet, no network needed. The reviews go back into Anki by review date, so your phone and computer carry on right where you left off.

It is a plugin for [KOReader](https://github.com/koreader/koreader), the open-source reading system for jailbroken Kindles.

> **Disclaimer:** This is **not** official Anki, and not a product of Amazon or KOReader.

<p align="center">
  <img src="assets/readme/showcase-kindle-en.png" width="100%" alt="Kindle Anki screens: today's deck list with 84 cards left, a multiple-choice question with tappable options A–D, and the answer view showing feedback, explanation, and four spaced-repetition rating buttons">
</p>

## Why Kindle Anki

- **Exam questions work like an exam.** Cards with options become interactive multiple choice: tap an option directly, see whether you were right, and read the explanation below. Short-answer, cloze, image cards, bold/sub-/superscripts and formulas work too, with undo back to the start of the round.
- **The same progress as your Anki.** Whole decks come to the Kindle for as long offline as you like, scheduled with the algorithm your Anki uses (**FSRS** or **SM-2**). The next sync enters every review in Anki by date.
- **Sync is not required.** With only an `.apkg` file (including Anki's default new export format), scan a QR code with your phone and send it straight to the Kindle. Imported packs are scheduled with FSRS as well, and updating a pack keeps existing progress.
- **Your phone does the typing.** Import packs, map front/back fields with a live e-ink preview, pick synced decks and paste keys from a phone or computer browser on your home Wi-Fi.
- **Stuck without your phone? Ask AI right on the card** *(optional)* — when a card or explanation doesn't click, tap **AI explain** on the Kindle for an instant explanation or multi-turn follow-up questions about that exact card (text, answer and images attached automatically, no re-typing). Choose from DeepSeek, Qwen, OpenAI, Claude and other compatible services with your own key; keys stay in Kindle plugin settings and are never written into packs.

## What you need

- A Kindle that is **already jailbroken** and runs **KOReader**. This project offers no jailbreaking methods; whether to jailbreak is your own decision and risk.
- Preferably **KOReader v2026.07 or newer**, which renders images, bold and sub-/superscripts directly in cards. Older versions fall back cleanly to plain text with a **View images** button.
- Your **home Wi-Fi** (for sync or QR browser import). Without Wi-Fi, a USB cable and the offline converter HTML are enough to import packs.

The UI ships in **English** and **Simplified Chinese**, following your KOReader language automatically (switch anytime under **Tools → Kindle Anki → Language / 语言**).

## Install

1. Download `kindleanki.koplugin-v<version>.zip` from [Releases](https://github.com/yizhixiaoheigou/kindle-anki/releases) and unzip it.
2. Connect the Kindle over USB and copy the `kindleanki.koplugin` folder into `koreader/plugins/` on the Kindle.
3. Eject the Kindle, then **exit KOReader completely and open it again**. Find it under **Tools → Kindle Anki**.

From then on no computer is needed: **Tools → Kindle Anki → Update** on the Kindle.

> [!TIP]
> **Rather not install it by hand?** Connect your Kindle via USB and send [docs/SETUP_WITH_AI.md](docs/SETUP_WITH_AI.md) to any AI assistant (Claude, ChatGPT, DeepSeek, etc.) with:
>
> *"Please follow this guide step by step to install Kindle Anki onto my Kindle."*
>
> Upgrading from the old `foloanki.koplugin`? Read the [migration notes](docs/MIGRATION.md) first.

## Get cards onto the Kindle

<p align="center">
  <img src="assets/readme/flow-sync-en.png" width="100%" alt="How cards reach the Kindle over home Wi-Fi from Desktop Anki, NAS container, Android AnkiDroid, or .apkg browser import">
</p>

### Option 1: Sync with your own Anki

Pick whichever fits where your cards live — the steps on the Kindle are the same for all:

| Where your cards live | What to install | Offline horizon |
|---|---|---|
| **Anki on a computer** (Mac, Windows, Linux, 25.07.5+) | Double-click `kindle-anki-sync-v<version>.ankiaddon` and restart Anki | Whole decks, FSRS / SM-2 |
| **An always-on NAS** | Official Anki in a container — [NAS steps](docs/ANKI_ON_NAS.md) | Whole decks, FSRS / SM-2 |
| **AnkiDroid on Android** | Install `Kindle-Anki-Android-v<version>.apk` — [steps & limits](docs/ANDROID.md) | Today + next 2 days (sync daily) |
| **iPhone only** | Use a computer or NAS with AnkiWeb in between *(AnkiMobile allows no external access)* | Whole decks via computer / NAS |
| **No PC, NAS or phone (self-hosted / direct AnkiWeb)** | Add `kindle-anki-engine-v<version>.zip` (**unofficial, direct AnkiWeb not recommended** — see risk note below) | Whole decks offline (at your own risk) |

**Quick setup on a computer:**

1. Back up first: in Anki, **File → Export**, format `.colpkg`.
2. In Anki, open **Tools → Kindle Anki Sync… → Pair a new device** to get a LAN address and 6-digit pairing code.
3. On the Kindle, tap **Tools → Kindle Anki → Sync with Anki → Anki on a computer, NAS or phone**, enter both (or do it on your phone), and choose decks.

From then on, study offline and tap **Sync now** whenever you want to send reviews back. See [Sync with your own Anki](docs/USER_GUIDE.md#5-sync-with-your-own-anki) for details.

<details>
<summary><b>No computer, phone or NAS in between: let the Kindle sync by itself (unofficial, at your own risk)</b></summary>

<br>

The Kindle can also connect to a self-hosted Anki sync server, or log in to AnkiWeb directly using the optional `kindle-anki-engine-v<version>.zip` binary ([setup steps](docs/USER_GUIDE.md#sync-without-anki-elsewhere)).

> [!WARNING]
> **AnkiWeb's [terms](https://ankiweb.net/account/terms) do not allow this login.** They allow desktop Anki, AnkiMobile, AnkiDroid and AnkiUniversal only. Your account may be suspended or removed, and direct login can stop working at any time. Always keep a `.colpkg` backup and prefer the options in the table above.

</details>

### Option 2: Import an `.apkg` file (no sync required)

<p align="center">
  <img src="assets/readme/showcase-phone-en.png" width="100%" alt="Phone companion page served by the Kindle: import .apkg with live e-ink preview on the left, Anki sync management on the right">
</p>

1. On the Kindle, tap **Tools → Kindle Anki → Import packs → Phone or computer browser**. A QR code appears.
2. With your phone on the same home Wi-Fi, scan the QR code and pick an `.apkg` file.
3. Mark which fields go on the **Front** and **Back**, check the live e-ink preview, and tap **Send to Kindle**.

No Wi-Fi? Open `Kindle-Anki-converter-v<version>.html` locally in any desktop browser, convert to `.zip`, and copy over USB ([steps](docs/USER_GUIDE.md#2-convert-on-a-computer-without-wi-fi)).

Progress on imported packs stays on the Kindle and does not go back to Anki. To keep devices in sync, use Option 1.

## Good to know

- **Card limits:** Audio, image occlusion and script-heavy cards cannot be displayed; study those in Anki. Math formulas are converted to readable characters with sub-/superscripts; tables are shown as plain text.
- **Privacy & local network:** This project runs **no servers**. Cards stay strictly inside your home network (aside from Anki's own sync with AnkiWeb). Local browser and LAN sync traffic are unencrypted HTTP — use them on home Wi-Fi only, never on public Wi-Fi. See [SECURITY.md](SECURITY.md) for ports and key storage.
- **In-plugin updates:** Checking for updates goes online only when you ask for it, fetches signed files and sends nothing.
- **Optional AI explain:** Tapping **AI explain** sends that card's text and images directly to the service you chose (DeepSeek, Qwen, OpenAI, Claude and others, or any compatible endpoint); bring your own key.

## Documentation

| Goal | Document |
|---|---|
| Install & daily use | [User guide](docs/USER_GUIDE.md) · [Set up with an AI's help](docs/SETUP_WITH_AI.md) · [Migrating from `foloanki`](docs/MIGRATION.md) |
| Sync without a PC | [Android app](docs/ANDROID.md) · [Anki on NAS](docs/ANKI_ON_NAS.md) |
| Security & privacy | [Open ports & key storage](SECURITY.md) |
| Release history | [Changelog](CHANGELOG.md) |
| Specs & protocol | [Pack format](docs/PACK_FORMAT.md) · [Device sync protocol](docs/SYNC_PROTOCOL.md) |
| Develop & build | [Contributing](CONTRIBUTING.md) · [Packaging](packaging/README.md) · [Anki add-on](anki-addon/README.md) · [Android](android/README.md) · [Sync engine](kindle-engine/README.md) |

Run the test suite:

```bash
python3 -m unittest discover -s tests -p 'test_kindle_*.py'
```

## License

MIT. Copyright (c) 2026 yizhixiaoheigou. The KOReader plugin (`plugin/kindleanki.koplugin/`), Anki add-on (`anki-addon/`), Android app (`android/`) and sync engine (`kindle-engine/`) are licensed **AGPL-3.0-or-later**. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for third-party code and trademark notices.
