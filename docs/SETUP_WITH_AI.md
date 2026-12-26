<p align="right">
  <a href="SETUP_WITH_AI.zh_CN.md">简体中文</a> · <strong>English</strong>
</p>

# Setup with an AI — send a screenshot or this page to any AI assistant

**How to use** (either way works):
- **Send a screenshot**: take a screenshot of the "Install with AI" card at the end of the demo video and drop it into any desktop AI (**Doubao, WorkBuddy, Codex, DeepSeek, ChatGPT, Claude**, …) with "Install this for me";
- **Or send the link / load the Skill**: give this page's link (or [`SKILL.md`](../SKILL.md) at the repository root) to your AI assistant with "Follow this document exactly and install Kindle Anki on my Kindle."

The only thing you do: **first exit KOReader on the Kindle back to the stock screen, then connect the Kindle to the computer with a USB cable.** If the AI says it cannot find the device, just follow the steps it gives you.

---

## Instructions for the executing AI

Your task: install (or upgrade) the KOReader plugin **Kindle Anki** on the user's Kindle, and import `.apkg` decks or pair the desktop Anki sync add-on when asked. **Only touch the user partition (the mass-storage part). Never touch the system partition; never delete user data.**

**First check your execution environment:**
- **Local Agent Mode** (WorkBuddy, Codex, Claude Code, Cursor, etc. with shell and file access): detect the OS and Kindle USB mount directly, perform the download, copy, verification, and deck/add-on setup yourself, and report each step in plain language.
- **Chat-Only Mode** (Doubao, DeepSeek, ChatGPT web/app without local disk access): **do not stop with "I cannot access your computer."** Ask one short question first ("Are you on Mac or Windows, and is KOReader already installed on your jailbroken Kindle?"), then walk the user through **one clear plain-language step (or one copy-paste command) at a time** until installation is complete.

### Step 0: environment

1. Detect the OS (macOS / Windows).
2. Find the Kindle mount point:
   - macOS: `/Volumes/Kindle` (check with `ls /Volumes`)
   - Windows: a new drive letter (e.g. `E:`); ask the user in Explorer if unsure

   **No mount point? Don't just tell the user to swap cables — first work out which
   kind of "not found" this is:**
   - Use the OS tools to see what identity the Kindle shows up as over USB:
     - macOS: `ioreg -p IOUSB -l -w 0 | grep -E '"USB Product Name"'`
       - **`RNDIS/Ethernet Gadget`** → case 1 below
       - **`Internal Storage`** → case 2 below
     - Windows: find it in Device Manager; an `RNDIS` / `NDIS` / network-adapter
       entry means case 1, a disk-drive / portable-device entry means case 2.
     (A vendor string containing `lab126`, or vendor ID `0x1949`, only tells you it
     is an Amazon device — it does **not** distinguish the two modes.)
   - **Case 1: the product name is `RNDIS/Ethernet Gadget` (USB ethernet mode).**
     That mode does not expose mass storage, so swapping cables or ports will never
     help. You must tell the user how to turn it off:
     1. On the Kindle, quit KOReader → **KUAL → USBNetwork → Toggle USBNetwork**
        (pick Disable if offered).
     2. **Unplug the USB cable, wait 3–5 seconds, then plug it back in** — the
        device is not re-enumerated without a replug; this step cannot be skipped.
     3. Re-check for the mount point.
     If the user's KUAL has no USBNetwork entry, ask them to describe or photograph
     the menus they see and judge from that. **Do not invent commands.**
   - **Case 2: the product name is `Internal Storage` (mass-storage mode) but there
     is still no drive.** The device is fine; the volume just is not attached —
     most often because it was "safely ejected" without the cable being unplugged.
     Do **not** send the user to toggle usbnet (it is not active in this mode). Have
     them **unplug, wait 3–5 seconds, and plug back in**; the drive should appear.
     Only if it still does not, suspect a damaged filesystem.
   - **The device is not visible at all** → only then is it cable/port/screen-lock:
     have the user try another cable or port, unlock the screen and replug once.

3. Verify `<mount>/koreader/` exists (KOReader installed). **If it does, skip to Step 1.**
   If not, follow the branches below instead of giving up.
   How to tell the two branches apart: look for jailbreak traces on the device (any
   one is enough) — `LanguageBreakRan`, `libkh/`, `mkk/`, `rp/`, `patchedUks.sqsh`.
   Present → Branch B; none at all → Branch A.

   **Branch A: the device is not jailbroken.**
   Tell the user plainly: KOReader requires a jailbroken Kindle; jailbreaking
   carries risks such as losing warranty and is the user's own decision. Point
   the way (do not perform it, do not provide jailbreak steps yourself):

   - Jailbreak index: the KOReader wiki's Installation on Kindle page
     (https://github.com/koreader/koreader/wiki) → prerequisites section,
     matching the device's firmware version
   - Once jailbroken, come back and continue with Branch B

   **Branch B: jailbroken, but no KOReader. You install it:**
   1. Open the Kindle install page at
      https://github.com/koreader/koreader/wiki (Installation on Kindle devices)
      and pick the method for the device's **firmware version** (the official page
      wins):
      - Firmware ≥ 5.16.3 → KUALA: install
        https://github.com/kasparcode/kuala/releases first
      - Firmware < 5.16.3 with KUAL already present → **unzip the package into the
        USB root**, then start it from KUAL
      - Jailbroken with WinterBreak (June 2026+), SpringBreak, Sanctuary, Véra or a
        similar newer method → have the user type `;kpm update`, `;kpm upgrade` and
        `;kpm install koreader` in the Kindle search bar, one after another
      - Only much older jailbreaks need Booklet/KOL (that route puts the KOL
        **bin files** — not the koreader package — into `mrpackages/`)
      If KUAL / MRPI are already installed, skip them; do not reinstall.
   2. **Pick the right package — this is the easiest step to get wrong.** The
      release page has four Kindle assets, chosen by firmware:

      | Asset | Applies to |
      |---|---|
      | `koreader-kindlehf-*.zip` | firmware **≥ 5.16.3** |
      | `koreader-kindlepw2-*.zip` | touch devices on firmware **≤ 5.16.2** |
      | `koreader-kindle-*.zip` (no suffix) | K4 / Kindle Touch / PW1 |
      | `koreader-kindle-legacy-*.zip` | keyboard Kindles: K2 / K3 / DX |

      Note that the glob `koreader-kindle-*` **matches all four** — do not just
      grab whichever one looks newest.
   3. Download the latest Kindle package from
      https://github.com/koreader/koreader/releases and install it the way chosen
      in item 1. If that is "unzip into the root": `<mount>/koreader/` and
      `<mount>/extensions/koreader/` must end up in the USB root (about 98M /
      2200+ files — run it in the background).
   4. Safely eject, then have the user start it via
      **KUAL → KOReader → Start KOReader** (the first run walks through setup).
      If the user has no KUAL yet, install it from the link on the same wiki page.
   5. Once KOReader starts, continue at Step 1 of this guide.

4. If `<mount>/koreader/plugins/foloanki.koplugin/` exists (the old
   predecessor): **do not delete it**; point the user to
   https://github.com/yizhixiaoheigou/kindle-anki/blob/main/docs/MIGRATION.md.

### Step 1: download

Preferred download from https://github.com/yizhixiaoheigou/kindle-anki/releases/latest:

- `kindleanki.koplugin-v*.zip` — required (the plugin)
- `kindle-anki-sync-v*.ankiaddon` — only when the user wants two-way sync with desktop Anki (see Step 6)
- **Source code (zip)** — only when batch-converting `.apkg` decks over USB: it contains the converter in `tools/` (Python standard library only, nothing to install)

> **If GitHub cannot be reached** (e.g. on networks in mainland China): the plugin, the add-on and the converter are also on the project's own website, https://kindle-anki.craftworklab.com/: the front page lists the current names in `release-files`, the files are at `https://kindle-anki.craftworklab.com/download/<name>`. Do not use third-party mirrors: a file copied over USB is not checked for our signature.
>
> **Version 0.3 or newer already installed?** No cable needed: **Tools → Kindle Anki → Update** on the Kindle.

The release's `Kindle-Anki-converter-v*.html` is the standalone browser converter for people: double-click it, choose the fields, and get the zip.

### Step 2: install/upgrade the plugin

1. Unzip the plugin zip; you get a `kindleanki.koplugin/` folder.
2. Copy it to `<mount>/koreader/plugins/kindleanki.koplugin/`, replacing any
   older copy as a whole.
3. Verify `<mount>/koreader/plugins/kindleanki.koplugin/_meta.lua` exists and
   contains `version`. (macOS leaves a crowd of `._*` AppleDouble files on FAT
   volumes — that is noise, ignore it when checking.)

### Step 3: convert a deck (when the user provides an `.apkg` for USB copy)

> If the user does not need USB batch import, skip Steps 3–4: once the plugin is loaded in KOReader, **Tools → Kindle Anki → Import packs → Phone or computer browser (recommended)** lets them scan a QR code on the same Wi-Fi and send any `.apkg` straight from their phone or computer browser.

For local conversion, inside the unzipped source folder run (stdlib only, any Python 3 ≥ 3.11; modern default Anki zstd `.apkg` exports work directly — **no** need to tick "Support older Anki versions"):

```bash
python3 tools/kindle_anki_importer.py "/path/to/deck.apkg" -o "/path/to/out/name.kindle-anki.json"
```

Use `py -3` on Windows. Output: `name.kindle-anki.json` +
`name.kindle-anki.media/` + `name.kindle-anki.zip`. If the deck has no images,
**no** `.media/` directory is produced — that is normal, do not go looking for
it on the device. If the report shows many `Skipped` cards, the deck may need
manual field mapping: have the user scan the Kindle's browser import page or
open the `.html` converter from the release and choose the fields there.

### Step 4: put the pack on the device

Copy **the json and the media folder** (not the zip) to:

```
<mount>/kindle-anki/packs/name.kindle-anki.json
<mount>/kindle-anki/packs/name.kindle-anki.media/
```

Create the directory if needed. Alternative: copy just the zip anywhere onto
the device and let the user pick it via **Import packs → A file already on this Kindle**.

### Step 5: finish (tell the user each item)

1. Safely eject the Kindle and unplug.
2. So the plugin loads:
   - KOReader was already installed on the device → **fully quit and reopen it**.
   - KOReader was just installed by this run (Branch B) → start it via
     **KUAL → KOReader → Start KOReader**.
3. Menu: **Tools → Kindle Anki**.
4. The first open of a pack asks for the daily new-card count (1–999, default 20).
5. Optional AI: on the Kindle choose **Tools → Kindle Anki → AI settings →
   Phone or computer browser (recommended)**. On the same Wi-Fi, scan the QR code,
   choose the provider on the page's **AI** tab (12 built-in providers including DeepSeek, Qwen, Doubao, GLM, OpenAI, Claude), enter its API key and the
   4-digit pairing code shown on the Kindle, tap **Get models** and save.

### Step 6: two-way sync with desktop Anki (optional)

When the user manages decks in desktop Anki (**Anki 25.07.5 or newer**) and wants review logs synced back:

1. **Back up Anki first**: in desktop Anki choose **File → Export** and export an `Anki Collection Package (.colpkg)`.
2. **Install the Anki add-on**:
   - Double-click `kindle-anki-sync-v*.ankiaddon` from Releases or the website (or build it from source via `python3 packaging/build_anki_addon.py kindle-anki-sync.ankiaddon`. Do not copy the source folder into Anki: it is not complete without the build).
   - Restart Anki (on Windows, allow Anki on private networks when the firewall asks).
3. **Pair over home Wi-Fi**:
   - In desktop Anki open **Tools → Kindle Anki Sync… → Pair a new device**; the window shows the LAN address and a 6-digit pairing code, valid for 10 minutes;
   - On the Kindle open **Tools → Kindle Anki → Sync with Anki → Anki on a computer, NAS or phone (recommended)**, enter the address and pairing code, and select the decks to sync. To type on a phone or computer instead, use the **Anki sync** tab of the browser page; the page also asks for the 4-digit code shown on the Kindle.

### Troubleshooting

| Symptom | Fix |
|---|---|
| Kindle mount point not found | work through Step 0 first: is the device enumerated over USB at all? **Enumerated but no drive = USBNetwork mode** — have the user turn usbnet off, then **replug once**; only after ruling that out try another cable/port, or replug with the screen unlocked |
| no `koreader/` directory | KOReader not installed — back to Step 0 |
| computer has no Python | Python is not required to convert decks: use **Import packs → Phone or computer browser (recommended)** over Wi-Fi after installing the plugin, or open the standalone `.html` converter from the release |
| Kindle Anki missing from the menu | KOReader was not fully restarted, or the plugin folder has an extra wrapper folder (must be `koreader/plugins/kindleanki.koplugin/_meta.lua`) |
| Kindle cannot reach desktop Anki | verify both devices are on the same home Wi-Fi, desktop Anki is open, and Windows Firewall allows Anki on private networks |

### Red lines (never violate)

- Never rewrite or delete the user's **data files** (packs, study progress, the
  legacy `/mnt/us/folo-anki/` directory, …). Overwriting the plugin folder itself
  when upgrading, as Step 2 says, is allowed.
- Never write API keys into pack JSON; keys belong only to KOReader plugin
  settings.
- Never perform or guide jailbreaking.
- Do not touch anything else on the device after finishing.
- **While KOReader is running, do not have the user plug the device into a
  computer to switch it into mass-storage mode** — that is officially unsupported
  and can take down KOReader, or the Kindle itself. Charge with a charger, or quit
  KOReader first.
