<p align="right">
  <a href="README.zh_CN.md">简体中文</a> · <strong>English</strong>
</p>

# Packaging

Local only. Do not upload Release zips without a separate approval.

## Host tests

```bash
python3 -m unittest discover -s tests -p 'test_kindle_*.py'
```

## Dev environment

The converter and server in `tools/` run on the Python standard library alone.
The venvs below exist only for PyInstaller builds.

```bash
python3 -m venv .venv && .venv/bin/pip install -r requirements-dev.txt
```

The universal2 build additionally needs an x86_64 CPython venv (any x86_64
Python 3.12, e.g. under `arch -x86_64` or from uv):

```bash
python3 -m venv .venv-x86_64 && .venv-x86_64/bin/pip install -r requirements-dev.txt
```

## macOS .app and Windows onedir (not released)

Since 0.2.0 the release ships the offline converter page instead (below).
These builds of the Python Tk app still work for local use.

### macOS .app (universal2)

Unsigned. Gatekeeper: right-click → Open. Apple Silicon and Intel.

```bash
.venv/bin/pyinstaller --noconfirm --clean --distpath dist/arm64 --workpath build/arm64 packaging/kindleanki.spec
arch -x86_64 .venv-x86_64/bin/pyinstaller --noconfirm --clean --distpath dist/x86_64 --workpath build/x86_64 packaging/kindleanki.spec
.venv/bin/python packaging/merge_universal_app.py \
  "dist/arm64/Kindle Anki Import.app" \
  "dist/x86_64/Kindle Anki Import.app" \
  "dist/Kindle Anki Import.app"
```

Output: `dist/Kindle Anki Import.app` (no Terminal window). Icons:
`python3 packaging/make_dock_icon.py` (needs Pillow) rewrites
`packaging/Kindle-Anki-Import.icns` and the Windows
`packaging/Kindle-Anki-Import.ico`.

### Windows onedir

On a Windows machine with Python 3 (Tcl/Tk) from python.org, copy this project
over and run:

```bat
packaging\build_windows.bat
```

The script creates `.venv-windows`, installs PyInstaller, and writes
`dist\Kindle-Anki-Import\Kindle-Anki-Import.exe` (windowed, no console).
Unsigned: SmartScreen may ask for "More info → Run anyway".
`desktop/Kindle-Anki-Import.bat` finds it in `dist\Kindle-Anki-Import`.

## Release files

```bash
./packaging/make_release_zips.sh 0.3.1
```

Writes into `dist/release/`:

- `kindleanki.koplugin-v<version>.zip`: the plugin, its Lua files plus `web/`
  (the browser import page). The script fails if `web/` is missing.
- `kindle-anki-engine-v<version>.zip`: the program for syncing without Anki on
  another machine, only when `scripts/build-kindle-engine.sh kindle` has put
  it into `dist/` before.
- `Kindle-Anki-converter-v<version>.html`: the computer converter, built by
  `packaging/build_standalone_html.py`. It is `web/index.html` with its
  scripts inlined and `KINDLE_ANKI_STANDALONE` set, so it converts and
  downloads only, with no Kindle API calls. It works from `file://` in current
  Chrome, Edge, Safari and Firefox (it needs `DecompressionStream`).
- `kindle-anki-sync-v<version>.ankiaddon`: the Anki add-on, built by
  `packaging/build_anki_addon.py`, which bundles the converter's card rules
  from `tools/` as `vendor/`. Its version comes from
  `anki-addon/kindle_anki_sync/manifest.json`.
- `Kindle-Anki-Android-v<version>.apk`: the Android app, only when
  `KINDLE_ANKI_KEYSTORE` names the signing key; see
  [android/README.md](../android/README.md).

The script ends with a list of the files this run wrote. An engine or app of
the same version from an earlier run is removed, not listed again.

## Signing: updates on the Kindle

Installed plugins take only what the release key has signed. Make it once, outside
the repository:

```bash
python3 packaging/sign_release.py new-key <file outside the repository>
```

It writes the private key to that file and the public half into
`plugin/kindleanki.koplugin/updatekey.lua`, which is committed. **Keep the private
key in two safe places.** If it is lost, no installed plugin can be updated again
and everyone has to install by hand; whoever steals it can install anything.

For each release:

1. Set the version in `_meta.lua` and write what is new, in both languages, in
   `packaging/update-notes.json`. The script stops if they do not agree. Check that
   the mirrors in `sign_release.py` still work.
2. `KINDLE_ANKI_RELEASE_KEY=<file> ./packaging/make_release_zips.sh <version>` signs the
   zips (`release.json` inside) and writes `update.json`.
3. Upload everything in `dist/release/`, `update.json` too, to a GitHub release with
   the tag `v<version>`, marked as the latest.
4. Publish the website with the same files, below.

## Website

`site/` is the website: static, without a build, in Chinese and English. After changes
in the plugin's `web/`, `assets/brand/` or `screenshots/`, `python3 scripts/build-site.py`
brings them into it. Released files stay out of Git; this puts both together:

```bash
python3 scripts/assemble-site.py <version>    # dist/release/ and site/ → dist/site/
(cd packaging/website && npx wrangler pages deploy --branch main)   # publishes: ask the owner first
python3 scripts/assemble-site.py --check https://kindle-anki.craftworklab.com
```

The files go to `download/`. The page shows a button with version and size for each
of them; without a release it links to GitHub only. Installed plugins look for updates
at the same place (`Updater.SITE` in `updater.lua`), first `update.json`, then the zips
it names. So there: keep the names, never cache `update.json` (`site/_headers`), and
answer 404 for a missing file (`site/404.html`; without it Pages sends the front page).
`no-transform` in `site/_headers` keeps Cloudflare from adding its statistics script to
anything but the front page, above all to the offline converter. `--check` tries all of this. Pages takes files up to 25 MiB; the engine's zip, our
largest, has 8 MB. Without the website, updates come from GitHub.

The Pages project is `kindle-anki`, on the owner's account; `wrangler` is logged in on
their Mac. The subdomain is set in the project's *Custom domains* at Cloudflare.

**How many use it.** `site/_worker.js` counts taps on the download buttons and Kindles
that look for an update: day, name, number, nothing about who. Only the two addresses in
`site/_routes.json` go through it. `python3 scripts/site-counts.py` on the owner's Mac
shows the numbers with GitHub's; visits are at Cloudflare under *Web Analytics*. The
numbers lie in the D1 database of `packaging/website/wrangler.toml`, made once with
`npx wrangler d1 create kindle-anki-counts` and, in that folder,
`npx wrangler d1 execute kindle-anki-counts --remote --file counts.sql`. The footer and
`SECURITY.md` say what is counted: change them together.

## Container image for a NAS

`anki-server/compose.yaml` names `ghcr.io/yizhixiaoheigou/kindle-anki-server`.
Until an image is published there, Compose builds it on the NAS. To publish
one for Intel/AMD and ARM, from the repository root, with Docker Buildx:

```bash
docker buildx build --platform linux/amd64,linux/arm64 -f anki-server/Dockerfile \
  -t ghcr.io/yizhixiaoheigou/kindle-anki-server:latest --push .
```
