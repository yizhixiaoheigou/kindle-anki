# Changelog

Notable changes to Kindle Anki. Format follows Keep a Changelog.

## Unreleased

- A tap chooses the file when importing a pack or an update from the Kindle's own
  storage. It took a long press, which the screen did not say.

## 0.3.1 — 2026-12-25

- **Update** on the Kindle goes through all addresses of our website and leaves a
  slow one for the next. A broken download goes on where it stopped. In China one
  of the two addresses hardly answered, and the update was often not found.
- The website and the offline converter from it no longer carry Cloudflare's
  visitor statistics, which it had added by itself.

## 0.3.0 — 2026-12-25 (website only)

### Sync with your own Anki

- Sync with your own Anki. A new add-on (`anki-addon/`) for Anki 25.07.5+
  gives your decks to the Kindle over home Wi-Fi: every card, with its state and
  the deck options. The Kindle then schedules like your Anki, with FSRS or SM-2,
  however long it is offline. At the next sync Anki enters the reviews on their
  own days, has the last word, and syncs to AnkiWeb and the phone. **Tools → Kindle Anki → Sync with Anki**. Imported packs are
  unchanged. The protocol is open to other devices
  ([docs/SYNC_PROTOCOL.md](docs/SYNC_PROTOCOL.md)).
- Android app: the Kindle syncs with AnkiDroid on your phone, with no computer
  and no AnkiWeb account ([docs/ANDROID.md](docs/ANDROID.md)).
- Anki that is always on, for a NAS: `anki-server/` runs the official Anki with
  the add-on in a container ([docs/ANKI_ON_NAS.md](docs/ANKI_ON_NAS.md)).
- Sync without Anki on another machine: the Kindle can log in to a sync server of
  your own or, unofficially, to AnkiWeb. This uses Anki's own engine in an extra
  program, `kindle-anki-engine`. AnkiWeb's terms do not allow it and your account
  may be suspended; the Kindle says so before it asks for the login.
- The browser page has an **Anki sync** tab: connect to your Anki or log in with
  a pasted password, choose decks, sync, and disconnect from a phone or
  computer. It needs the 4-digit code from the Kindle's screen, and shows the
  same notice before a login to AnkiWeb.
- A sync shows how far it is, with a bar and about how many minutes are left, on
  the Kindle and on the page. The Kindle does not fall asleep before it is done.
  The sync menu says when the last sync was and whether anything is missing.
- Sync is safer where something goes wrong: reviews not yet on the server
  survive a replaced collection and a crash, an account cannot be changed or
  left without a word about them, a picture replaced in Anki is fetched again,
  and a full Kindle is said instead of leaving half a picture.
- Syncing without Anki on another machine prepares cards almost four times as
  fast on the Kindle.
- Decks that contain a filtered deck can be synced; the add-on used to fail.

### Cards and scheduling

- Cards look as they do in Anki: superscripts and subscripts (`10⁻³ m²` used to
  read `10-3 m2`), and bold for bold, coloured, underlined and highlighted
  text. Import a pack once more to get this; its progress stays.
- Formulas are readable: `\(f_{ck} \geqslant 20\)` is shown as f<sub>ck</sub> ≥ 20,
  no longer as LaTeX source. Fractions are written a/b, roots √x. Synced cards
  come once more for this; packs have to be converted and imported again.
- Superscripts and subscripts in answer options, too.
- Imported packs are scheduled with FSRS, the algorithm of today's Anki.
  A forgotten card keeps part of its interval instead of starting over, and
  comes back at the end of the same round. Reviews are shuffled daily. Earlier
  progress carries over. A new card rated Good now returns after about 2, 14
  and 59 days (before: 1, 3 and 8).
- **Undo rating**, back to the start of the round, for packs and synced decks.
- On a card: change the text size, or **Never show this card again** (for
  synced decks, Anki suspends it).
- A missed card that is the last of the round no longer comes back at once, and
  leaving it out no longer counts as all done.
- Typing `m2` counts as `m²`.
- A typed `a+b/c` is no longer taken for `(a + b)/c`.
- An ordinary note with cloze markup in it is shown as in Anki, no longer skipped.

### Packs and converters

- Anki's default export works as it is: both converters read the new `.apkg`
  format, so *Support older Anki versions* no longer has to be checked.
- Import a newer version of a pack without losing progress: each card keeps its
  schedule, star, and AI chat. If cards would be dropped, you are asked first.
- Updating a pack goes back to the old version if the new one arrives damaged.
- Updating a pack no longer takes one image question for another, and survives
  a power cut half way; so does deleting one.
- Choice cards with all options in one field: the right answer no longer moves
  when it is a number that is also an option's text, or when an image of an
  option is missing. Convert such decks again.
- Formulas in choice cards no longer decide the answer by mistake: an `A` in
  `\(A=\pi r^2\)` is no option A, the 2 of `\(x^2\)` no second option, and the
  bars of `\(||x||\)` separate nothing. Convert such decks again.
- Choosing another file while the browser page converts no longer mixes the two.
- A failed import leaves nothing half-copied, and says why in plain words.
- Deleting a pack while it is being studied no longer brings its progress back.
- The browser page deletes the pack you tapped even if another has the same file
  name, and ends a study session that is open on it.
- Packs with Chinese names no longer share their AI chats.
- The Python converter's zip no longer contains images of an earlier export.

### Screens and speed

- Setting up the AI takes less: choose the service (12 of them, addresses included), enter
  the key, tap **Get models** and choose one, on the page or on the Kindle. The Anthropic
  format works, too, so Claude can be used directly. The addresses of GLM, Doubao and
  Gemini were put together wrongly before, and newer models of OpenAI and others refused
  the requests over settings they no longer take.
- **AI explain** can explain the card at one tap; typing a question is the second choice.
- Chinese is typed on nine keys, like on a phone: whole sentences at once, with a column to
  choose the syllable. It replaces KOReader's Pinyin keyboard when asking AI and typing
  answers; the menu can turn it off.
- Updates install on the Kindle itself: **Tools → Kindle Anki → Update**. They come
  from our website, else from GitHub through the fastest mirror, else from GitHub.
  Or download the plugin yourself and send it with the import page. Only files with
  our signature are installed, and you can switch back to the previous version.
- The study screens on the Kindle are new, and use the whole screen:
  - Tap the option itself. The answer says **Correct** or **Not quite** in large
    type, marks the right option and yours, and makes the likely rating black.
  - The deck list starts with how many cards are left today. A tap on a synced
    deck starts it.
  - The end of a round shows how you rated the cards and goes on with the next
    deck, or sends the ratings to Anki.
  - Latin letters and digits in a card have a font that goes with the Chinese one.
- When the back of a card starts with the whole question again, the answer page
  leaves that out, so that the answer is in sight at once. This is for imported and
  synced cards; the cards themselves do not change.
- Screens and wording on the Kindle:
  - **Study more** goes on with cards you have not learned; it used to start
    with the ones you had just finished.
  - Cancel and Back return to the pack list instead of KOReader's file list,
    and so does closing the import page after a pack has arrived.
  - The daily number is asked for as what it is: new cards, with reviews on top.
  - Single choice has no tick boxes. Ticking options no longer redraws the card
    or jumps back to the top of a long question. The answer marks the right ones.
  - "All done" appears only when it is.
  - The keyboard no longer covers **Save** in the AI settings (the system prompt
    is set on the browser page).
- Cards you have not touched are no longer written to the settings file, and
  those from earlier versions leave it. With 8,000 cards a Kindle stood still
  for 5 seconds at every tenth rating. Packs also open much faster.
- A new installation follows KOReader's language instead of starting in Chinese.
  Existing ones stay as they are.
- The browser page is in English when the Kindle's screens are, and the offline
  converter when the browser is not Chinese. Both were in Chinese only.
- The browser page is redrawn: each tab fits a phone's screen, and the send button
  stays in reach.
- Closing a card, or tapping beside a window, leads back to the deck or the pack
  list, no longer out of Kindle Anki.
- A question so long that it would push the answer off the screen comes after it.
- Typing an answer starts in Pinyin when the answer is Chinese.

## 0.2.0 — 2026-10-20

- The computer converter is now one offline HTML file,
  `Kindle-Anki-converter-v0.2.0.html`: the Kindle's browser import page with
  its scripts inlined. It opens by double-click on macOS, Windows and Linux,
  converts in the browser and downloads the zip for USB. It replaces the
  unsigned macOS `.app`, the Windows build and the Python fallback zip in the
  release, so both converters now run the same code. The Python Tk app still
  runs from source (`python3 tools/kindle_import_app.py`) and still serves
  port 8766.
- Converting real decks:
  - A deck exported with chapter subdecks takes the parent deck's name
    ("高项合并", not "高项合并::05 信息系统工程"), and chapters sort by number
    (第2章 before 第10章).
  - Images inside choice options are kept: they join the question's images
    and the option says which one ("（见图） （图2）"). An image-only option no
    longer disappears and shifts the letters.
  - "Basic (and reversed card)" and similar reverse templates import their
    reverse cards with front and back swapped, instead of skipping them.
  - Notes with a `{{type:Field}}` box fill **Type answer**'s expected answer.
  - Options written on one line ("A. 30% B. 20% C. 40% D. 50%") become a
    choice card.
  - Tables keep each row on one line with " | " between cells; list items
    keep "•" or their number.
  - An answer that is an option's own text picks that option; a word such as
    "The mitochondria" is no longer read as the letters A, C, D. A back that
    starts with an English word ("A good plan…") is no longer an answer label.
  - Image names with spaces or Chinese characters, which Anki stores
    URL-encoded, find their files.
  - A card side with more than 8 images keeps the first 8 instead of making
    the whole conversion fail.
  - The browser converter reads only the images cards use, one at a time,
    instead of unpacking every media file at once; a 31 MB deck with 7,500
    audio files went from about 800 MB of memory to about 200 MB.
  - A cloze card whose number is not in the note is reported as
    `cloze_not_found`, and an `.apkg` with no cards says so.
- Plugin:
  - Packs whose names contain ".." (such as "Ch 1..3" or "Words... part 2")
    now import, upload and delete normally; real path tricks are still
    refused.
  - Study progress is saved when you close a card with the title-bar X, when
    KOReader saves its settings or goes to sleep, and when the reader closes.
  - Cards whose question is only an image show that image above the answer
    too, including from **View images** on KOReader before v2026.07. The
    type-answer box says the question is an image.
  - **AI explain** skips card images it cannot send instead of failing. With
    text-only models such as DeepSeek it retries once without images, and a
    failure shows the provider's own error message.
  - Asking AI no longer switches KOReader's keyboard to Pinyin for good: the
    plugin uses Pinyin only while it is set to Chinese, then restores your
    layout.
- An `.apkg` exported without *Support older Anki versions* (Anki's default)
  is now refused with re-export steps in Chinese. The converters used to
  read the placeholder `collection.anki2` such exports carry and fail with
  "no importable cards". A file with only `collection.anki21b` used to leave
  the browser page stuck on 正在读取….
- For a note type the converter does not recognise, the desktop converter
  pre-ticks a back field named like an answer (解释, 释义, Answer…) or the
  first one with text, instead of the last field, which is often Audio.
- The browser page previews a Cloze note as its first card, shows an
  image-only field as （图片）, and says image occlusion notes will be
  skipped.
- The converters import Cloze notes: each cloze number becomes a card that
  hides that deletion as `[...]` (or its hint) and reveals it on the back,
  followed by Back Extra. **Type answer** checks a single-answer cloze.
  Anki's image occlusion notes are skipped with their own reason.
- A card side that is only an image now converts; before, an image-only
  front or back counted as empty and the card was skipped.
- When nothing in an `.apkg` converts, the desktop converter and the browser
  page now say how many cards were skipped for which reason and what to
  change, instead of only "no importable cards".
- AI setup suggests DeepSeek: on a Kindle without AI settings, the browser
  page and the Kindle's own AI dialog fill in `https://api.deepseek.com` and
  `deepseek-flash`, so only the key is left to enter. A Kindle that already
  has AI settings keeps them; the page learns only whether AI is set up.
- AI now uses only the settings saved on the Kindle; a pack's `ai` block is
  ignored. This removes the pack-endpoint confirmation, since a local key can
  no longer go to a server a pack names.
- **AI settings** offers the same three ways as **Import packs**: phone or
  computer browser (a QR code that opens the page's AI tab, with the pairing
  code first), the computer converter, or typing on the Kindle. **AI
  explain** without settings offers to set them up.
- The **Import via browser** screen on the Kindle now shows the page address
  as a QR code too. The page itself notices when it is opened inside WeChat,
  QQ, DingTalk, Alipay, Weibo, or Lark and explains how to open it in the
  phone's browser instead.
- The plugin menu now sits directly under **Tools** instead of **Tools →
  More tools**.
- Redesigned the plugin and the browser import page.
  - Plugin: **Open packs** is a full-screen list with what is left to study
    today; a deck screen shows today's plan with counted buttons; single-deck
    packs skip the deck list. Cards put progress in the title, show the
    question above the answer, and keep the four ratings in one row. A round
    ends with a rating summary. The plugin menu groups import and AI
    settings into submenus.
  - Browser page: three tabs (Import, Packs, AI); field mapping uses
    front/back toggles with a live Kindle preview of the first note; one
    button converts and sends; deleting a pack asks inline.
- **Import from computer** now stops a download past 512 MB and removes its
  temporary zip after importing or failing.
- Fixed: importing a pack whose file name or title is already on the Kindle
  said "Imported" although the existing pack was kept unchanged. The plugin
  and the browser page now say it was not replaced and how to update it.
- Fixed: the study day now turns over at the Kindle's local midnight. It used
  the UTC day, so in China the daily new-card count reset at 08:00 and late
  evening reviews counted toward the next morning.
- Added **Language / 语言** to the plugin menu (Simplified Chinese or
  English). The card progress line now follows it too.
- The Kindle import page now polls twice a second while nobody is connected
  (was 20 times a second around the clock) and closes itself after 30
  minutes without visits, so it no longer drains the battery or stays open
  on the LAN for days.
- Security: pack zips are now unpacked with KOReader's own libarchive reader
  (`ffi/archiver`, KOReader 2025.08+), which checks every name first, writes
  only regular files, and caps the unpacked size at 1 GB. Older KOReader
  still uses `unzip`, but a zip whose names cannot be listed is now refused
  instead of extracted blind. The old code asked for a module that does not
  exist (`ffi/archive`) and passed any zip when `unzip -Z1` was unsupported,
  as on busybox.
- Security: the Kindle import page (`:8767`) now requires uploads as
  `application/zip`, refuses requests whose `Host` is a public name, and
  refuses writes whose `Origin` is another site. Before this, any website
  the user had open could push packs onto the Kindle with a plain form POST,
  and a DNS-rebinding page could list and delete packs.
- Fixed: the plugin now refuses packs whose choice cards have non-integer,
  out-of-range, or duplicate `correct_indices`, non-text options, or non-text
  `expected_answers`, matching the converter's own rules. Such a pack used
  to load and then crash KOReader when the card's answer was shown.
- Security: the converter's `/ai-settings` endpoint (`:8766`) now locks after
  5 wrong pairing codes; saving the AI settings again issues a new code. The
  code comes from `secrets` instead of `random`. Before this, the 4-digit code
  could be brute-forced from the LAN in about a second, leaking the API key.
- Security: **Remember on this computer** now writes
  `~/.kindle-anki/ai-settings.json` as 0600 and tightens an existing file.
  Note that 0.1.0 said the key is stored only on the Kindle; with this option
  on, it is also stored in plain text on the computer.
- Fixed cards showing raw HTML (`<div style=…>`, `&#39;`) on KOReader older than
  v2026.07, whose TextViewer cannot render HTML. Those builds now get plain
  text, and card images open from a **View images** button. The AI chat
  "Previous page"/"Next page" buttons no longer crash on those builds.
- Added **Import via browser**: the plugin now opens a small LAN page
  (`http://<kindle-ip>:8767`) where a phone or computer browser converts an
  `.apkg` entirely in the browser and uploads the finished pack straight onto
  the Kindle. No desktop converter or USB needed; the Kindle still never
  unpacks Anki files — only finished kindle-anki zips are accepted. The
  browser converter is a byte-compatible port of the Python pipeline
  (`plugin/.../web/`), pinned by Node↔Python conformance tests. The page can
  also push AI settings (endpoint/model/API key) onto the Kindle with the
  4-digit pairing code shown in the same dialog — write-only, never readable
  back through the page, JSON-only, and locked after 5 wrong codes. The page also lists existing packs and can delete
  them (progress and AI chats included) through the plugin's own guards.
- Added "Setup with an AI" (`docs/SETUP_WITH_AI.md`): hand the page to any AI
  assistant, plug the Kindle in over USB, and the AI installs the plugin,
  converts, and imports packs. When KOReader is missing, the guide walks
  through installing MRPI and KOReader (jailbreak is only pointed to, never
  taught).

## 0.1.0 — 2026-09-15

Initial public release.

- KOReader plugin `kindleanki.koplugin`: study `*.kindle-anki.zip` packs with
  short-answer and choice cards (images included), a day-granularity SM-2
  scheduler, starred and retry-missed queues, USB and LAN (port 8766) pack
  import, a daily new-card limit, and optional direct-to-AI explanations with
  the API key stored only on the Kindle.
- Desktop converter: `.apkg` to Kindle pack with front/back field mapping
  (Tkinter app, web page fallback, USB share). Runtime is stdlib-only. Packs
  are named after the deck by default, with an optional pack-name field before
  converting; the name labels the pack on the Kindle and the output files.
- AI setup without typing: paste endpoint/model/key into the converter's
  AI settings and pull them onto the Kindle with a 4-digit pairing code.
  Keys still never touch pack JSON.
- Unsigned prebuilt apps via PyInstaller: macOS universal2 `.app` and a Windows
  onedir, assembled locally (see packaging/README.md).
- Docs: user guide, pack format, migration from `foloanki`; English and
  Simplified Chinese throughout.
