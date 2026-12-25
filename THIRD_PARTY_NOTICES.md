# Third-party notices

This project includes code derived from the following third-party sources.
All third-party contributions remain the property of their respective owners.

## FoloToy AI Passport (`tools/anki_importer.py`)

Portions of `tools/kindle_apkg.py` are derived from the FoloToy AI Passport
project's `tools/anki_importer.py`, licensed under the MIT License:

> MIT License
>
> Copyright (c) 2026 FoloToy
>
> Permission is hereby granted, free of charge, to any person obtaining a copy
> of this software and associated documentation files (the "Software"), to deal
> in the Software without restriction, including without limitation the rights
> to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
> copies of the Software, and to permit persons to whom the Software is
> furnished to do so, subject to the following conditions:
>
> The above copyright notice and this permission notice shall be included in all
> copies or substantial portions of the Software.
>
> THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
> IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
> FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
> AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
> LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
> OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
> SOFTWARE.

## Word list of the nine-key keyboard

`plugin/kindleanki.koplugin/ninekey/words.txt` is made from
[Rime's pinyin-simp](https://github.com/rime/rime-pinyin-simp) dictionary, which
is derived from the Android Pinyin IME of the Android Open Source Project. Both
are licensed under the Apache License 2.0; the text and what was changed are in
`plugin/kindleanki.koplugin/ninekey/LICENSE.txt`.

## Runtime environments

- The KOReader plugin (`plugin/kindleanki.koplugin/`) runs inside
  [KOReader](https://github.com/koreader/koreader) (AGPL-3.0-or-later). It
  contains no KOReader source code and is itself licensed AGPL-3.0-or-later
  (see `plugin/kindleanki.koplugin/LICENSE`).
- The Anki add-on (`anki-addon/`) runs inside [Anki](https://github.com/ankitects/anki)
  (AGPL-3.0-or-later) and is licensed AGPL-3.0-or-later. The container in
  `anki-server/` installs Anki from its official packages.
- The Android app (`android/`) uses the public interface of
  [AnkiDroid](https://github.com/ankidroid/Anki-Android), contains none of its
  code, and is licensed AGPL-3.0-or-later. `android/gradlew`,
  `android/gradlew.bat` and `android/gradle/wrapper/` are the Gradle wrapper
  (Apache-2.0).
- `kindle-engine/` is linked with [Anki](https://github.com/ankitects/anki)'s
  Rust library (AGPL-3.0-or-later), fetched unchanged at build time, and is
  licensed AGPL-3.0-or-later. The built program also contains the libraries in
  `kindle-engine/Cargo.lock`, among them SQLite (public domain), zstd (BSD),
  rustls and ring (Apache-2.0/ISC/MIT) and QuickJS (MIT).
- All other project code is MIT.
- `Anki` and `Kindle` are trademarks of their respective owners. This project
  is not affiliated with, endorsed by, or sponsored by Anki (Ankitects),
  AnkiDroid, Amazon, or the KOReader project.
