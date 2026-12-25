<p align="right">
  <a href="README.zh_CN.md">简体中文</a> · <strong>English</strong>
</p>

[![Host tests](https://github.com/yizhixiaoheigou/kindle-anki/actions/workflows/ci.yml/badge.svg)](https://github.com/yizhixiaoheigou/kindle-anki/actions/workflows/ci.yml)

# Kindle Anki

Study your Anki cards on a Kindle: e-ink, no network needed. The reviews go back
into Anki, and your phone and computer carry on from there.

It is a plugin for [KOReader](https://github.com/koreader/koreader), the open-source
reading system for jailbroken Kindles.

<p align="center">
  <img src="screenshots/en-choice.png" width="32%" alt="A single-choice question on the Kindle: tap one of the options A to D">
  <img src="screenshots/en-choice-answer.png" width="32%" alt="After a wrong choice: the right option and the reader's are marked, the explanation follows, and four rating buttons show when the card comes back">
  <img src="screenshots/en-library.png" width="32%" alt="The list of decks: 84 cards left today, with each deck's number on the right">
</p>

- **Exam questions work like an exam.** Cards with options become multiple choice: tap an
  option, see if it was right, and read the explanation below. Question-and-answer, cloze and
  image cards work too.
- **The same progress as your Anki.** Whole decks come to the Kindle, for as long offline as
  you like, scheduled with the algorithm your Anki uses (FSRS or SM-2). The next sync enters
  every review in Anki.
- **Sync is not required.** With only an `.apkg` file, scan a code with your phone and send it
  to the Kindle. Those cards are scheduled with FSRS as well.
- **Your phone does the typing.** Import, choose decks and paste keys in the browser of a phone
  or computer.
- **Ask an AI about a card** (optional, with your own endpoint and key).

**This is not official Anki, and not a product of Amazon or KOReader.**

## What you need

- A Kindle that is **already jailbroken** and runs KOReader. This project offers no jailbreaking
  methods; whether to jailbreak is your own decision and risk.
- Preferably KOReader v2026.07 or newer, which shows images, bold and sub- and superscripts in
  the card. Older versions show plain text, with images behind a **View images** button.
- Your home Wi-Fi. Without Wi-Fi, a USB cable is enough to import cards.

The screens are in English or Chinese, like your KOReader; change it under **Tools → Kindle Anki →
Language / 语言**. The page in the browser follows.

## Install

1. Download `kindleanki.koplugin-v<version>.zip` from
   [Releases](https://github.com/yizhixiaoheigou/kindle-anki/releases) and unzip it.
2. Connect the Kindle over USB and copy the folder `kindleanki.koplugin` into `koreader/plugins/`
   on the Kindle.
3. Eject the Kindle, then **exit KOReader completely and open it again**. The plugin is under
   **Tools → Kindle Anki**.

From then on no computer is needed: **Tools → Kindle Anki → Update** on the Kindle.

Rather not do it yourself? Give [this page](docs/SETUP_WITH_AI.md) to any AI assistant and let
it take you through. Coming from the old `foloanki.koplugin`, read the
[migration notes](docs/MIGRATION.md) first.

## Get cards onto the Kindle

### One way: sync with your own Anki

Pick one; the steps on the Kindle are the same for all:

| Your cards are in | What to install |
|---|---|
| Anki on a computer (Mac, Windows or Linux, 25.07.5 or newer) | Double-click `kindle-anki-sync-v<version>.ankiaddon` and restart Anki |
| AnkiDroid on an Android phone | `Kindle-Anki-Android-v<version>.apk`: [steps and limits](docs/ANDROID.md) |
| A NAS that is always on | Anki in a container: [steps](docs/ANKI_ON_NAS.md) |
| Only an iPhone | Use a computer or NAS, with AnkiWeb in between. Anki on the iPhone lets no other app in |

On a computer:

1. Back up first: in Anki, **File → Export**, format `.colpkg`.
2. In Anki, click **Tools → Kindle Anki Sync… → Pair a new device**. It shows an address and a
   pairing code.
3. On the Kindle, tap **Tools → Kindle Anki → Sync with Anki → Anki on a computer, NAS or phone**,
   enter both, and choose decks.

From then on, tap **Sync now** when you have studied. The Android way brings only the cards of
today and the next two days, so sync daily there.
[More about syncing](docs/USER_GUIDE.md#5-sync-with-your-own-anki)

<details>
<summary><b>No computer, phone or NAS in between: let the Kindle sync by itself (unofficial, at your own risk)</b></summary>

The Kindle can also use a sync server of your own, or log in to AnkiWeb directly. It needs one
more file, from `kindle-anki-engine-v<version>.zip`:
[steps](docs/USER_GUIDE.md#sync-without-anki-elsewhere).

**AnkiWeb's [terms](https://ankiweb.net/account/terms) do not allow this login.** They allow Anki
on the computer, AnkiMobile, AnkiDroid and AnkiUniversal only. Your account may be suspended or
removed, and this can stop working at any time. Keep a backup, and prefer the ways in the table.

</details>

### The other way: import an `.apkg` file

<p align="center">
  <img src="screenshots/en-page-import.png" width="32%" alt="The page on a phone: front and back fields chosen, with a preview of the card on the Kindle">
  <img src="screenshots/en-page-anki.png" width="32%" alt="The page on a phone: sync status, choose decks, sync now">
</p>

1. On the Kindle, tap **Tools → Kindle Anki → Import packs → Phone or computer browser**. A QR
   code appears.
2. With the phone on the same Wi-Fi, scan it with the camera and pick the `.apkg` on the page.
3. Choose which field is the front and which the back, look at the preview, and tap
   **Send to Kindle**.

Without Wi-Fi, double-click `Kindle-Anki-converter-v<version>.html` on a computer, convert, and
copy the zip to the Kindle over USB: [steps](docs/USER_GUIDE.md#2-convert-on-a-computer-without-wi-fi).

Progress on imported packs stays on the Kindle and does not go back to Anki. To keep both the
same, sync instead.

## Good to know

- Sound, image occlusion and cards that rely on scripts cannot be shown; study those in Anki.
  Formulas are shown with plain characters, tables as text only.
- This project has no servers: cards travel only inside your home network (apart from Anki's own
  sync with AnkiWeb). The page and the sync are not encrypted, so use them on your home Wi-Fi and
  never on a public network. [Which ports open, and where keys are kept](SECURITY.md)
- Checking for updates goes online only when you ask for it, fetches files and sends nothing.
- AI is optional. Tapping **AI explain** sends that card's text and images to the service
  you chose (DeepSeek, Qwen, OpenAI, Claude and others, or any compatible one). You need your own key.

## All documents

| To | Read |
|---|---|
| Use it | [User guide](docs/USER_GUIDE.md) · [Set up with an AI's help](docs/SETUP_WITH_AI.md) · [Moving from the old plugin](docs/MIGRATION.md) |
| Sync without a computer | [Android phone](docs/ANDROID.md) · [NAS](docs/ANKI_ON_NAS.md) |
| Stay safe | [What is open on your Wi-Fi, and where keys are kept](SECURITY.md) |
| See what changed | [Changelog](CHANGELOG.md) |
| Build something with it | [Pack format](docs/PACK_FORMAT.md) · [Sync protocol, for other devices too](docs/SYNC_PROTOCOL.md) |
| Work on it | [Contributing](CONTRIBUTING.md) · [Packaging](packaging/README.md) · [Add-on](anki-addon/README.md) · [Android app](android/README.md) · [Sync engine](kindle-engine/README.md) |

Run the tests with `python3 -m unittest discover -s tests -p 'test_kindle_*.py'`; the tools they
need are in [Contributing](CONTRIBUTING.md).

## License

MIT. Copyright (c) 2026 yizhixiaoheigou. The KOReader plugin
(`plugin/kindleanki.koplugin/`), the Anki add-on (`anki-addon/`), the Android
app (`android/`) and the sync engine (`kindle-engine/`) are licensed
AGPL-3.0-or-later. Third-party code and trademark notes:
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
