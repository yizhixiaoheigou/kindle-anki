<p align="right">
  <a href="README.zh_CN.md">简体中文</a> · <strong>English</strong>
</p>

# Kindle Anki for Android

Serves the [sync protocol](../docs/SYNC_PROTOCOL.md) from AnkiDroid on the
phone. For users: [docs/ANDROID.md](../docs/ANDROID.md).

Plain Java and Android's own views, no libraries. AGPL-3.0-or-later.

## Build

Needs JDK 17 or newer and an Android SDK with platform 36 (`ANDROID_HOME`).

```bash
cd android
./gradlew testDebugUnitTest lintDebug assembleDebug
```

The release build is signed when these are set, and unsigned otherwise:
`KINDLE_ANKI_KEYSTORE` (file), `KINDLE_ANKI_KEYSTORE_PASSWORD`, and, if they
differ, `KINDLE_ANKI_KEY_ALIAS` (`kindle-anki`) and `KINDLE_ANKI_KEY_PASSWORD`.
Android installs an update only when it is signed with the same key: never
lose it, and never commit it.

```bash
./gradlew assembleRelease
```

## Files

- `AnkiDroid.java`: AnkiDroid's interface for other apps, the only file that
  knows its names. `Anki.java` is what the rest sees; tests use a fake one.
- `Sync.java`: one sync, the counterpart of the add-on's `engine.py`.
  `Buttons.java` works out when a card returns; `Ledger.java` keeps what was
  entered.
- `SyncServer.java`, `Devices.java`: HTTP on port 8768 and pairing.
- `CardConverter.java`, `assets/cards.js`: cards become Kindle cards with the
  browser converter's code (`convert.js` is copied from
  `plugin/kindleanki.koplugin/web/` by the build), run in a hidden WebView.
- `Pictures.java`: images from the folder the owner picked.
- `SyncService.java`: keeps the server running; `MainActivity.java`: the screen.

## What AnkiDroid does not offer

Learned from its source and by trying (2.25.3):

- Answers are entered with the current time; there is no way to give another.
- While it holds a prepared study queue, it refuses an answer for any card but
  the top one, still reports success, and shows the owner its error report
  window. So `AnkiDroid.answer` makes it drop that queue first, and `Sync`
  checks every answer.
- A search with several decks needs brackets: `(did:1,2) is:new`.
- Images can be added but not read.
- Its sync can only be started by opening it.
