<p align="right">
  <a href="README.zh_CN.md">简体中文</a> · <strong>English</strong>
</p>

# kindle-anki-engine

A program that runs on the Kindle and lets it sync Anki decks by itself, with a
sync server of the owner's own or, unofficially, with AnkiWeb. For owners who
have no Anki running on a computer or NAS. Installing and using it:
[USER_GUIDE.md](../docs/USER_GUIDE.md#sync-without-anki-elsewhere).

**AnkiWeb's [terms](https://ankiweb.net/account/terms) allow only Anki,
AnkiMobile, AnkiDroid and AnkiUniversal to connect.** The plugin says so before it
asks for a login. This program does not pass itself off as one of them: it
announces itself as `kindle-anki (unofficial)`. If AnkiWeb blocks it, that is not to
be worked around.

## How it works

```
plugin (ankisync.lua) ⇄ 127.0.0.1:8769 ⇄ this program ⇄ sync server or AnkiWeb
```

- Inside is Anki's own Rust library, unchanged, in the version pinned in
  `Cargo.toml`. The exchange with the server, the scheduling and the rendering
  of cards are Anki's code.
- To the plugin it speaks the protocol of the add-on
  ([SYNC_PROTOCOL.md](../docs/SYNC_PROTOCOL.md)), always with whole decks, plus
  `POST /v1/login` (`server`, `user`, `password`), `/v1/logout` and `/v1/quit`.
- The Kindle's reviews wait in the plugin. A sync fetches what other devices did,
  enters the reviews as the add-on would, dated back to when they were given, and
  sends them on. `src/engine.rs` and `src/whole.rs` follow `engine.py` and
  `wholedeck.py`: change them together.
- The server's collection is never replaced by the Kindle's. When only one can
  stay, the Kindle fetches the server's and enters again what it had not sent.
- Images are fetched for the cards that show them, made no larger than 1200
  pixels, and removed once the plugin has them. Sounds are not fetched, and
  nothing is uploaded.
- Most Kindles believe they are in Greenwich. The end of a study day follows the
  time zone the owner's other devices noted in the collection.
- It runs only while the plugin syncs, uses about 20 MB of memory, and ends by
  itself after 15 minutes without a request.

Its files are in `/mnt/us/kindle-anki/ankiweb`: a copy of the collection, and
`ledger.db` with the login key and what became of each review.

## Build and test

```bash
scripts/build-kindle-engine.sh kindle   # 32-bit ARM, static; tried on firmware 5.16.2
scripts/build-kindle-engine.sh linux    # for the tests
KINDLE_ANKI_ENGINE=$PWD/dist/kindle-anki-engine-linux \
  python3 -m unittest tests.test_kindle_engine   # needs the `anki` package
```

The tests run Anki's own sync server on this machine. They never contact
AnkiWeb.

To move to a newer Anki: change both tags in `Cargo.toml`, run `cargo update -p
anki -p anki_proto`, compare the numbers in `src/calls.rs` (a test does), and check
the two rules marked "since 26.08" in `src/whole.rs`.

License: AGPL-3.0-or-later, like Anki.
