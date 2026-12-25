<p align="right">
  <a href="USER_GUIDE.zh_CN.md">简体中文</a> · <strong>English</strong>
</p>

# Kindle Anki — install and import

For people who already have a jailbroken Kindle running KOReader. This is not
an official Anki product, connects to AnkiWeb itself only if you choose to, and is not an Amazon or KOReader
official plugin.

## 1. Install the plugin (once)

1. Install [KOReader](https://koreader.rocks/) if it is not already on the Kindle.
   v2026.07 or newer shows card images inside the card; older builds show the
   card as plain text and open its images from a **View images** button.
2. Copy the folder `kindleanki.koplugin` into KOReader's `plugins` directory:
   `/mnt/us/koreader/plugins/kindleanki.koplugin/`
   On USB this is `Kindle/koreader/plugins/kindleanki.koplugin/`.
3. If you previously installed `foloanki.koplugin`, delete that old folder so
   two plugins do not register the same menu.
4. Eject the Kindle and **fully quit KOReader**, then reopen it. A partial
   restart can keep the old plugin in memory.
5. Open **Tools → Kindle Anki**.

Packs already under `/mnt/us/folo-anki/` still list. New imports go to
`/mnt/us/kindle-anki/packs/`. See [MIGRATION.md](MIGRATION.md).

### Update

**Tools → Kindle Anki → Update → Check for updates**. It goes online only when you
tap it. If there is a new version you see what changed, and it is downloaded and
installed after your yes; then KOReader restarts. Cards, progress and settings
stay. The sync engine for the Kindle itself is updated along with it, if you have it.

- **Update from**: automatic by default. First our website
  `kindle-anki.craftworklab.com`, then GitHub through the fastest mirror that
  answers, then GitHub itself. You can also settle on one of them.
- **If the Kindle cannot get there**: download `kindleanki.koplugin-v<version>.zip`
  on a phone or computer, leave it zipped, choose it in the
  [import page](#easiest-convert-in-a-phonecomputer-browser-no-converter-needed),
  and tap **Install** on the Kindle. Or copy it to the Kindle over USB and use
  **A plugin file already on this Kindle** under Update. Safari on a Mac may unzip
  it by itself; use another browser there.
- **Switch back to the previous version** is the last item. Should a new version not
  even show its menu, connect the Kindle over USB, delete `kindleanki.koplugin` in
  `koreader/plugins/`, and rename the hidden folder
  `.kindleanki.koplugin.previous` to `kindleanki.koplugin`.

Every release is signed. A file somebody has changed does not install, wherever it
comes from. Version 0.2.0 and older cannot do this: install a new one by hand once,
as above.

## 2. Convert on a computer without Wi-Fi

With the Kindle on the same Wi-Fi, skip this section: open the Kindle's
import page (section 3) in the computer's browser instead.

Without Wi-Fi, use the offline converter: `Kindle-Anki-converter-v<version>.html`
from the release. It is the same page as the Kindle's, in one file. Double-click
it on macOS, Windows, or Linux; it opens in the browser, installs nothing, and
sends nothing anywhere.

1. Choose an Anki `.apkg`. Anki's default export settings are fine; *Support
   older Anki versions* may be checked or not.
2. Type a **pack name** if you want one. Left empty, the pack is named after
   the deck read from the file; this name labels the pack on the Kindle and
   names the zip.
3. Tap **Front** / **Back** on the fields you want. The preview shows the first
   note as the Kindle will. Nothing is ticked beforehand: every note type needs
   at least one field on each side.
4. Tap **Convert and download .zip**. You get `name.kindle-anki.zip`.
5. Copy that zip onto the Kindle over USB (any folder), then on the Kindle
   use **Tools → Kindle Anki → Import packs → A file already on this Kindle**.

The page never uploads your deck and does not write API keys into the pack.

Developers can also run the Python converter from source:
`python3 tools/kindle_import_app.py` (Python 3 with Tcl/Tk), or
`desktop/Kindle-Anki-Import.command` / `desktop/Kindle-Anki-Import.bat`. It
writes the zip plus an unpacked `name.kindle-anki.json` and
`name.kindle-anki.media/`, and serves them on port 8766 for the Wi-Fi import
below.

## 3. Import on the Kindle

### Easiest: convert in a phone/computer browser (no converter needed)

1. Kindle and phone/computer on the same Wi-Fi.
2. **Tools → Kindle Anki → Import packs → Phone or computer browser (recommended)**. A dialog shows
   the address, for example `http://192.168.1.20:8767/`, and the same address
   as a QR code.
3. Scan the QR code with the phone camera, or type the address in a browser.
   If you scan with WeChat (or QQ, DingTalk, Alipay…), the page opens inside
   that app and says so: tap **···** at the top right and choose to open it
   in the browser (Safari on iPhone), where picking the file works better.
4. The page is in the language of the Kindle's own screens (**Tools → Kindle Anki →
   Language / 语言**). Pick the Anki `.apkg` in it. Every note type has a row; tap it to see
   **all** its fields, each with an "e.g. …" snippet of its real content. Tap
   **Front** or **Back** on each field you want — nothing is
   pre-selected. A preview below shows both sides of the first note, so a
   wrong field is easy to spot. The row then names the fields you chose.
5. Tap **Send to Kindle**. The conversion
   runs inside the browser and card content stays on your device; the
   Kindle then shows "Imported …" and the pack is ready. It refuses, and
   marks the note type in red, until every note type has at least one front
   and one back field. **Download .zip** gives you the same pack as a file
   instead.

What converts: Basic-style notes become short-answer cards, notes with
option fields become choice cards, and Cloze notes become one card per cloze
number (the hidden part shows as `[...]`, or `[hint]`, and the back shows
it as `[answer]`). Reverse templates such as "Basic (and reversed card)"
import their reverse cards too. A side may be just an image; images inside
choice options join the question's images and the option names its image
("（图2）"). Audio is dropped, so a back
that is only audio is skipped, and Anki's image occlusion notes are not
supported. If nothing in the file can be converted, the page lists why each
card was skipped and what to change.

The **Packs** tab lists what is already on the Kindle. **Delete** asks once more, then removes the pack together with its study
progress and AI chats — the same as the plugin's own Manage packs. The
**AI** tab saves AI settings onto the Kindle (see below).

The page also has an **AI** tab: choose the service, paste its API key and
the 4-digit pairing code shown in the same Kindle dialog (not asked again if
the Anki tab has it), and choose one of its models;
they are saved straight into the Kindle's plugin settings — no typing the
long key on the Kindle keyboard. The page can write the key but can never
read it back. After 5 wrong pairing codes the page stops accepting AI
settings; tap **Stop now** on the Kindle and open the page again for a new
code.

Leave the dialog's **Stop** for when you are done; the small server on port
8767 closes with it. It also closes by itself after 30 minutes with no
visits. It has no password — home Wi-Fi only, like the Python
converter's port 8766. The Kindle never unpacks Anki files itself; it only
receives the finished pack.

### Over USB

Copy a zip from the offline converter (section 2) onto the Kindle and use **Import packs → A file already on this Kindle**.

### From the Python converter (Wi-Fi, developers)

This needs the Python converter run from source (section 2). Keep its window open. The dock on the right shows the LAN IP in large
type (for example `192.168.1.10`). Use **Copy IP** if you want to paste it.
Port **8766** has no password. Home Wi-Fi only.

1. Kindle and computer on the same Wi-Fi.
2. **Tools → Kindle Anki → Import packs → Computer converter over Wi-Fi**.
3. Type that IP (it is remembered next time).
4. Pick the pack. The plugin downloads it itself.

If macOS asks to allow Python incoming connections, allow it on a home network.

To remove a pack: **Tools → Kindle Anki → Manage packs**, or the menu icon
at the top left of **Open packs**. Progress and AI chats for that pack go with it.

**Updating a pack**: after editing or adding cards in Anki, export and import
again. Each card keeps its progress, star, and AI chat, and the daily new-card
count stays. If the new file lacks cards the Kindle has, you are asked first;
those cards and their progress go only after a yes. A pack with the same name
but no card in common counts as another pack and replaces nothing.

Daily new-card count is set on the Kindle the first time you open the pack, not
during conversion. The study day, and with it the daily count and due dates,
turns over at the Kindle's local midnight.

A new installation follows KOReader's language: Simplified Chinese for Chinese,
English for everything else. One from before that stays in Chinese unless you
changed it. Switch with **Tools → Kindle Anki →
Language / 语言**.

## 4. Study and optional AI

**Open packs** starts with how many cards are left today. Below are the decks
synced from Anki and the packs you imported, with today's cards on the right. A
tap on a synced deck starts it. A tap on a pack shows today's plan and **Start
studying**; missed, starred and browse-all are there too, with their counts.

- Question and answer, cloze: **Show back** reveals the answer under the
  question, or above it when the question is so long that it would push the
  answer off the screen. A back that starts with the whole question again is
  shown without it.
- Multiple choice: tap the option. If several apply, tap them all, then **Check
  my choices**. The answer says **Correct** or **Not quite**, and marks the right
  option and yours. When a question does not fit on the screen, the letters are
  at the bottom and the text scrolls.
- The four ratings show when the card returns. **Again** is black after a wrong
  choice, **Good** after a right one: a suggestion, any of them works.
- A card rated Again comes back at the end of the same round, until you know it.
- **Undo rating** returns to the previous answer so you can rate it again, back
  to the start of the round.

At the end of a round you see how you rated the cards. Go on with the next deck,
send the ratings to Anki, or go back to the list. The ✕ at the top right stops
at any time; your progress is saved. For decks from your own Anki, see section 5.

Imported packs are scheduled with FSRS, the algorithm of today's Anki, with
its default settings and a goal of remembering 90%. A new card rated Good
returns after about 2, 14 and 59 days; one you forget keeps part of its
interval. Progress made with an earlier version of the plugin carries over.
Reviews come in another order each day; new cards keep the pack's order.

On a card:

- The menu icon at the top left changes the text size, for all cards.
- **Never show this card again**, in the same menu, takes a card out of study.
  **Cards taken out of study** on the deck's screen brings it back. A card of
  a synced deck is suspended in Anki at the next sync; bring it back there.

Superscripts, subscripts and bold are shown as in Anki; coloured, underlined
and highlighted text is shown bold. KOReader before v2026.07 shows no
formatting and writes `f_(ck)`. A pack imported with an earlier version has to
be exported and imported once more for this; its progress stays.

Progress on imported packs stays on the Kindle. To study the decks in your own
Anki and send the reviews back, see section 5.

Optional AI uses one set of settings saved on the Kindle; a pack's own AI
fields are ignored. **Tools → Kindle Anki → AI settings** offers three ways
to set it up, matching the three ways to import packs:

- **Phone or computer browser (recommended)**: the Kindle shows a QR code
  that opens the page's **AI** tab, plus a 4-digit pairing code. Choose the
  service, enter its API key and the code, tap **Get models**, choose one, and
  save. In a long list, type part of a name under **Model**. The page can
  write the key but never read it back. Once AI is set up, empty fields keep
  what the Kindle already has; another service needs its own key.
- **Computer converter over Wi-Fi** (the Python converter run from source):
  paste your config into the converter's **AI settings**, then enter the computer's IP and the converter's pairing
  code on the Kindle. After 5 wrong codes the converter stops handing out the
  settings; click **Save** in its AI settings again for a new code.
- **Type it on the Kindle**: choose the service, enter the key, and tap **Get
  models** there, too.

The list has DeepSeek, Qwen, Kimi, GLM, Doubao, MiniMax, Hunyuan, SiliconFlow,
OpenAI, Claude, Gemini and OpenRouter, with their addresses. For another
service or a relay, choose **Other (OpenAI format)** or **Other (Anthropic
format)** and enter its address. That is also the way for the international
sites of Qwen, Kimi, GLM and MiniMax: the listed ones are the Chinese sites.
If a service gives no list of models, type the name from its website.

With the plugin in Chinese, questions and Chinese answers are typed on a nine-key
Pinyin keyboard like a phone's: type a whole sentence, then tap it above the keys,
or **更多** for all words. The left column narrows down the syllable, **分词** splits
one (xi'an), **英文** opens KOReader's letters. Untick **Tools → Kindle Anki →
Nine-key Pinyin keyboard** to get KOReader's own Pinyin keyboard back.

**AI explain** below a card offers two things: an explanation of the card at
one tap, or a question you type. You can ask on afterwards; each card keeps
its chat. Before AI is set up, it offers to do that first.
Requests POST the card text and images (base64) to the endpoint; plain
`http://` sends the key unencrypted.

## 5. Sync with your own Anki

Kindle ⇄ Anki on your computer or NAS ⇄ AnkiWeb ⇄ phone. An add-on inside
Anki gives cards to the Kindle and enters its reviews. Only Anki talks to
AnkiWeb; the Kindle never needs that login. This is separate from imported
packs, which keep working as before.

**Set up once**

1. Back up: in Anki, **File → Export**, format `.colpkg`, with media.
2. Double-click `kindle-anki-sync.ankiaddon` (Anki 25.07.5 or newer) and
   restart Anki.
3. If you use AnkiWeb, click **Sync** in Anki once and log in.
4. **Tools → Kindle Anki Sync…** shows an address. Click **Pair a new
   device** for a 6-digit code, valid for 10 minutes.
5. On the Kindle: **Tools → Kindle Anki → Sync with Anki → Anki on a computer,
   NAS or phone**. Enter the address and the code. To type them on a phone or
   computer, tap **Fill it in on a phone or computer instead**, open the address
   shown, and enter the Kindle's 4-digit code in the page's **Anki sync** tab.
6. Choose decks (a deck includes its subdecks) and tap **Done: get these decks
   now**.

If your computer is often off, the Kindle can sync with AnkiDroid on your
phone instead ([ANDROID.md](ANDROID.md)), or a NAS can keep an Anki running for it
([ANKI_ON_NAS.md](ANKI_ON_NAS.md)).

If the computer's address changes later: **Sync with Anki → Change address or
connect again**, enter the new address, and leave the code empty.

**Every day**

- Synced decks are listed under **Open packs**, below "From Anki". The first sync
  brings every card of the decks you chose, later ones only what changed. If you
  stop while cards are coming in, the next sync goes on from there. The Kindle
  and the page show how far it is and about how long it still takes. The Kindle
  does not fall asleep before it is done.
- Study needs no Wi-Fi, for as long as you like. The Kindle decides what is due
  with the algorithm and deck options of your Anki (FSRS or SM-2), daily limits
  included. Each answer is saved on the Kindle at once.
- When you sync, Anki enters each answer on the day you gave it, and its result
  counts. It can differ from the Kindle's by a day or two, because Anki adds a
  little chance to long intervals.
- Through the phone app it is less: today's cards and those of the next two
  days, at most 500 per deck, because AnkiDroid does not tell other apps a
  card's state. Sync daily there.
- **Sync**, to the right of "From Anki", hands the reviews back and gets fresh
  cards. Anki must be open. You can cancel a sync; no review is lost, and none is
  counted twice.
- The buttons show when a card returns. A card you miss comes back at the end
  of the round. If it is the last one, the round ends and you can look at it
  again from there.
- A card you also reviewed on the phone in the meantime counts once: the
  phone's review stands.
- The phone shows the reviews after it syncs. If Anki could not reach
  AnkiWeb, the Kindle says so.

**Good to know**

- Audio, image occlusion, and cards that need scripts are not shown; study
  those in Anki. Text is plain, as with imported packs.
- Formulas (`\(…\)`, `\[…\]`) are shown in plain characters with raised and
  lowered text, such as f<sub>ck</sub> ≥ 20. Fractions are written `(a + b)/c`,
  roots `√(…)`, and formulas of several lines line by line. What has no such
  character is named: `vec(AB)`, `overline(A + B)`.
- **Disconnect** removes the synced decks from the Kindle, not from Anki. It warns when
  reviews have not been sent.
- To shut a lost Kindle out: **Tools → Kindle Anki Sync… → Remove selected
  device**.

### Sync without Anki elsewhere

The Kindle can hold a copy of your collection and sync it by itself. Everything
under "Every day" is the same.

1. Copy `kindle-anki-engine` to the Kindle as
   `kindle-anki/engine/kindle-anki-engine` (over USB; create the folder). One file
   is meant for every Kindle; so far it was tried on one, with firmware 5.16.2.
2. **Sync with Anki**, then one of:
   - **A sync server of my own**: the address, name and password of the sync
     server you run ([Anki's manual](https://docs.ankiweb.net/sync-server.html)).
   - **Log in to AnkiWeb (unofficial)**: read the notice first.
3. Choose decks. The first login fetches the whole collection, without its
   images and sounds; images come only for the cards that show them.

**With a long password**, log in from a phone or computer. In the login window
tap **Fill it in on a phone or computer instead**, open the address shown, and
enter the 4-digit code in the page's **Anki sync** tab. The same page chooses
decks, syncs and disconnects, for every way to sync; later it is under **Sync
with Anki → Manage it on a phone or computer**. Do not leave the Kindle on a card
meanwhile. The way from the page to the Kindle is not encrypted:
home Wi-Fi only.

**About AnkiWeb.** Its [terms](https://ankiweb.net/account/terms) allow only
Anki, AnkiMobile, AnkiDroid and AnkiUniversal to connect. The Kindle says openly
that it is none of them. Your account may be suspended or deleted, and AnkiWeb
may block this at any time. Export a `.colpkg` backup now and then.

- The password is sent once and not saved. The Kindle keeps a login key, as
  Anki does; whoever holds the Kindle can use it. **Disconnect** removes it. If
  the Kindle is lost, change your AnkiWeb password.
- The Kindle never replaces the collection on the server. If one of the two has
  to give way, it is the Kindle's copy; reviews not sent yet are entered again.
- When a study day ends follows the time zone of your other devices.
- With the USB cable plugged in, some Kindles have no internet.

Not official Anki.
