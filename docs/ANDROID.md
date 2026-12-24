<p align="right">
  <a href="ANDROID.zh_CN.md">简体中文</a> · <strong>English</strong>
</p>

# Sync through your Android phone

Your cards are in AnkiDroid on your phone? Then the Kindle can sync with the
phone directly. No computer has to be on, and you do not need an AnkiWeb
account.

```
Kindle ⇄ Kindle Anki on the phone ⇄ AnkiDroid ⇄ AnkiWeb ⇄ your other devices
```

The app is small and shows no cards itself. It gives AnkiDroid's cards to the
Kindle and enters your answers in AnkiDroid, which schedules them. Each sync
brings the cards of today and the next two days; only the add-on for a computer
or NAS can hand over whole decks for a longer time offline.

You need Android 7 or newer, [AnkiDroid](https://ankidroid.org/) 2.25 or newer, and the
phone and the Kindle on the same home Wi-Fi. An iPhone cannot do this: Anki on
the iPhone does not let other apps read cards or enter answers. Use a
[computer](USER_GUIDE.md#5-sync-with-your-own-anki) or a [NAS](ANKI_ON_NAS.md)
there.

## Set up once

1. Back up: in AnkiDroid, menu → **Export collection**.
2. Install `Kindle-Anki-Android-v<version>.apk`, open it, and allow access
   to AnkiDroid.
3. Switch on **Let the Kindle sync**. Tap **Pair a new device** for a 6-digit code.
4. On the Kindle: **Tools → Kindle Anki → Sync with Anki**. Enter the address
   and the code from the phone, then choose decks.
5. Are there pictures on your cards? AnkiDroid does not hand them to other
   apps, so cards with pictures are left out at first. If the phone has a
   folder named `AnkiDroid`, tap **Pick the AnkiDroid folder** and choose it.
   AnkiDroid from Google Play keeps its files where Android hides them; then
   those cards stay on the phone.

## Every day

- Study on the Kindle, with or without Wi-Fi, and tap **Sync now** when you
  are home. The app does not have to be open.
- AnkiDroid is up to date at once. For a computer or another phone, AnkiDroid
  has to sync too. It does so when you open it, if you have switched that on, or
  tap the notification after a Kindle sync.
- Reviewed on a computer? Let AnkiDroid sync before the Kindle does, so that
  it knows.

## When something does not work

- **The Kindle cannot reach the phone.** Open the app once; some phones stop
  background apps. To keep that from happening, set the app's battery use to
  unrestricted (and allow auto-start, where the phone has that setting).
- **The address changed.** Compare it with the one in the app. On the Kindle:
  **Sync with Anki → Change address or connect again**; leave the code empty.
- **"AnkiDroid did not answer".** Open the app on the phone; it says what is
  missing.

## Good to know

- An answer from an earlier day counts for the day of the sync: AnkiDroid takes
  no other date. On a computer or NAS it keeps its own day.
- The app takes 4:00 as the start of Anki's day, as Anki does by default.
- The app contacts nobody but AnkiDroid. Only paired Kindles can use it, on
  your home network; see [SECURITY.md](../SECURITY.md).
- Change between phone and computer only after the Kindle has sent its
  reviews.

Building the app: [android/README.md](../android/README.md).

Not affiliated with AnkiDroid or Anki.
