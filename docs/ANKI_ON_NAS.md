<p align="right">
  <a href="ANKI_ON_NAS.zh_CN.md">简体中文</a> · <strong>English</strong>
</p>

# Anki that is always on

The Kindle syncs with your own Anki, so an Anki has to be running at home.
If your computer is often off, let a NAS or another always-on machine do it.
`anki-server/` builds a container with the official Anki and our sync add-on.
It needs Docker with Compose, about 2 GB of disk and 600 MB of memory, on an
Intel, AMD or 64-bit ARM processor.

Your computer and phone keep their own Anki as before. All of them meet on
AnkiWeb:

```
Kindle ⇄ Anki on the NAS ⇄ AnkiWeb ⇄ phone, computer
```

## Set up

1. On the computer, click **Sync** in Anki, then keep a backup: **File →
   Export**, format `.colpkg`.
2. Copy this project to the NAS, on its own disk. In
   `anki-server/compose.yaml` fill in `KINDLE_ANKI_ADDRESS` with the NAS's
   address. If `id` on the NAS does not show uid and gid 1000, change `user`.
3. In `anki-server/` run:

   ```bash
   mkdir -p data && docker compose up -d --build
   ```

4. Open Anki's window with a VNC viewer at `<NAS address>:5907`. On a Mac:
   Finder → **Go → Connect to Server** → `vnc://<NAS address>:5907`. The
   password is in `anki-server/data/screen-password.txt`.
5. In that window choose the language, then click **Sync** and log in to
   AnkiWeb. You log in to Anki itself; our add-on never sees the password. Anki says
   that this collection is empty and offers to download: answer **Yes**. If
   it ever asks you to choose a side here, choose **Download**; *Upload*
   would replace your cards with this empty collection.
6. When your decks are there: **Tools → Kindle Anki Sync… → Pair a new
   device**, then enter the address and the code on the Kindle (**Tools →
   Kindle Anki → Sync with Anki**).

The window is not needed after that. Every Kindle sync has Anki sync with
AnkiWeb first and again at the end. If the Kindle says that Anki needs a full
sync, open the window and choose there.

## Good to know

- **Port 8768 is taken** (`port is already allocated`): in `compose.yaml` write
  `"8778:8768"` instead, and add the new port to the address, for example
  `KINDLE_ANKI_ADDRESS: "192.168.1.20:8778"`. Enter it like that on the Kindle.
- **The download is slow or stuck in China:** remove the `# ` in front of the
  three `args` lines in `compose.yaml` and start it again. The parts then
  come from Tsinghua University's mirror.
- **Home network only.** Do not forward ports 8768 or 5907 to the internet.
  VNC is not encrypted; after setup you can delete the `5907` line in
  `compose.yaml` and run `docker compose up -d` again.
- **`anki-server/data/`** holds the collection, Anki's automatic backups, the
  AnkiWeb login and the paired devices. Keep it private, and never open it
  with a second Anki. To copy it, run `docker compose stop` first.
- **Update:** put the new project files in place, keep `data/`, and run
  `docker compose up -d --build`. The add-on is replaced; paired devices stay.
- **Anki's version** is fixed in the `Dockerfile` (`ANKI_VERSION`), so a new
  Anki never arrives unasked.
- **Closing Anki's window** restarts it after a few seconds.
- Log: `docker compose logs --tail 50`.
