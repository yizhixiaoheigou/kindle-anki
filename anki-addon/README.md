<p align="right">
  <a href="README.zh_CN.md">简体中文</a> · <strong>English</strong>
</p>

# Kindle Anki Sync, the Anki add-on

Study your own Anki decks on a jailbroken Kindle, or any e-reader that runs
KOReader, and get the reviews back into Anki.

- The Kindle fetches all cards of the decks you choose, then works without
  Wi-Fi for as long as you like. It schedules them as Anki does.
- Your answers are entered by Anki's own scheduler, FSRS or SM-2, with the
  time you gave them, and Anki's result counts. Your phone sees them after AnkiWeb has synced.
- Basic, cloze and custom note types, with pictures. No sound, no image
  occlusion. Formulas are shown in plain characters, with raised and lowered text.
- The add-on never sees your AnkiWeb login. It only answers devices you have
  paired, on your home Wi-Fi.

**You need** Anki 25.07.5 or newer, and on the Kindle the plugin from
<https://github.com/yizhixiaoheigou/kindle-anki>. Computer and Kindle must be
on the same Wi-Fi, with Anki open while the Kindle syncs.

**Set up**

1. Back up: **File → Export**, format `.colpkg`.
2. Install the add-on and restart Anki. If Windows asks whether Anki may use
   the network, allow it for private networks, or the Kindle cannot connect.
3. **Tools → Kindle Anki Sync… → Pair a new device** shows an address and a
   code.
4. On the Kindle: **Tools → Kindle Anki → Sync with Anki**. Enter both and
   choose decks.

Do not forward port 8768 to the internet.

This page is also the text for the add-on's page on AnkiWeb. The code is in
`kindle_anki_sync/`; `packaging/build_anki_addon.py` makes the `.ankiaddon`
file. AGPL-3.0-or-later. Not affiliated with Anki, Amazon or KOReader.
