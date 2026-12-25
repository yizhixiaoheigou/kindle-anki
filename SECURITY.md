<p align="right">
  <a href="SECURITY.zh_CN.md">简体中文</a> · <strong>English</strong>
</p>

# Security

- Do not put API keys in pack JSON. Converter `save_package` strips `ai.api_key`.
  Store keys only in KOReader plugin settings.
- The LAN pack server binds `0.0.0.0:8766` with no authentication. Use home
  Wi-Fi only. Anyone on that LAN can download converted decks.
- `GET /ai-settings` on `:8766` hands the converter's AI settings, API key
  included, to whoever sends the 4-digit pairing code shown in the converter
  window. After 5 wrong codes it refuses every request until the AI settings
  are saved again, which issues a new code. **Remember on this computer**
  stores the settings, key included, in plain text at
  `~/.kindle-anki/ai-settings.json`, readable by your user only (0600).
- **Updates** install code, so only files signed with the release key are taken,
  whichever way they come: our website, GitHub, a GitHub mirror run by strangers, a
  file on the Kindle, or `POST /api/update` on `:8767`, which anyone on the LAN can
  call. The reader confirms each on the Kindle. Checking for updates happens only
  when asked, and requests nothing but the files. KOReader does not verify HTTPS
  certificates; the signature stands in for that. Someone in between can still hide
  that a new version is out.
- **The website** counts, per day, how often each file's download button was tapped
  and how often a Kindle looked for an update there; it stores a day, a name and a
  number, nothing about who asked. Its front page also has Cloudflare's visitor
  statistics. The downloaded files have no such thing, and the plugin reports nothing.
- The Kindle-side browser-import page binds `0.0.0.0:8767` with no
  authentication. Same home-Wi-Fi rule; anyone on that LAN can upload a pack
  onto the Kindle or read its pack list. It rejects raw `.apkg` uploads —
  the browser must convert first. Uploads must be sent as `application/zip`,
  so other websites cannot push packs cross-site. Requests whose `Host` is a
  public name (DNS rebinding) and writes whose `Origin` is another site are
  refused; open the page by the Kindle's IP, a single-label name, or a
  `.local`/`.lan`/`.home` name. AI-settings writes via
  `POST /api/ai-settings` require the 4-digit pairing code shown on the
  Kindle screen, sent as `application/json` (so other websites cannot
  submit it cross-site); after 5 wrong codes the endpoint locks until the
  page is stopped and reopened with a new code. `POST /api/ai-models` (the list of
  models) needs the code, too. A stored key is only ever sent to the service it was
  entered for: another address needs a key of its own. Writes are write-only: the page can replace the profile but can
  never read the stored key, progress, or settings back. The page's Anki tab
  (`POST /api/anki`) needs the same code for everything, also for looking, and
  shares the 5 tries. With the code one can see the account name and deck names,
  connect or log in, sync, and disconnect. The page is plain HTTP: an AnkiWeb password typed
  there crosses your Wi-Fi unencrypted, so log in on home Wi-Fi only, or type the
  password on the Kindle. The plugin does not store or log it. `DELETE /api/packs`
  shares the unauthenticated posture: anyone on the LAN can delete a pack
  (with its progress and AI chats). Names must resolve to a pack the store
  lists; path traversal never reaches the store.
- The Anki add-on binds `0.0.0.0:8768` while Anki has a profile open. Only
  paired devices get cards or enter reviews: pairing needs the 6-digit code
  shown in Anki (10 minutes, one use, closed after 5 wrong tries), and each
  device then sends its own 192-bit token. Anki stores only a hash of it; the
  Kindle stores the token in KOReader's settings. A paired device can read
  the decks' cards and their images and enter reviews; it cannot edit or delete notes,
  read other files, or see your AnkiWeb login. Traffic is plain HTTP, so someone
  who can listen on the Wi-Fi can read the cards and the token: home Wi-Fi
  only, and never forward port 8768 to the internet. Remove a lost device in
  **Tools → Kindle Anki Sync…**.
- The Android app binds the same port on the phone while **Let the Kindle
  sync** is on, on whatever Wi-Fi the phone has joined. Pairing, tokens and
  what a paired device may do are the same as for the add-on. It can read your
  whole AnkiDroid collection, and the shared `AnkiDroid` folder if you pick it;
  Android asks you for both. It makes no connections of its own. Switch it off
  on Wi-Fi you do not trust. Remove a lost device in the app.
- `kindle-anki-engine`, only if you install it and log in: it listens on
  `127.0.0.1:8769` on the Kindle while a sync runs, for the plugin, with a new
  token each time. It connects only to AnkiWeb or the server you entered;
  certificates are checked against KOReader's bundle. The password goes to that
  server once and is not saved. The login key and a copy of your collection are
  in `/mnt/us/kindle-anki/ankiweb`, readable by anyone who connects the Kindle
  over USB. With an `http://` server of your own, password and cards travel
  unencrypted: home network only.
- AI requests to an `https://` endpoint are encrypted, but the server
  certificate is not verified: KOReader's TLS library defaults to no
  verification and ships no CA bundle. On a network you do not trust, a
  man-in-the-middle could read the API key. Use AI on trusted Wi-Fi, and use
  a key you can revoke.
- Pack JSON and zips are plaintext study material.

Report issues privately to the repository owner. Do not file packs or keys in
public issues.
