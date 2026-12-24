#!/bin/bash
# Assemble the plugin zip, the offline converter page, the Anki add-on, and,
# when a signing key is given, the Android app. Does not upload anything.
set -euo pipefail
root="$(cd -- "$(dirname "$0")/.." && pwd)"
version="${1:-$(sed -n 's/.*"CFBundleShortVersionString": *"\([^"]*\)".*/\1/p' "$root/packaging/kindleanki.spec" | head -n 1)}"
version="${version:-0.1.0}"
out="$root/dist/release"
stage="$(mktemp -d "${TMPDIR:-/tmp}/kindle-anki-release.XXXXXX")"
trap 'rm -rf "$stage"' EXIT

fail_if_forbidden() {
  local zip_path="$1"
  local names
  names="$(unzip -Z -1 "$zip_path")"
  if printf '%s\n' "$names" | grep -E '(^|/)foloanki|(^|/)anki_importer\.py$|\.apkg$'; then
    echo "forbidden path inside $zip_path" >&2
    exit 1
  fi
  while IFS= read -r name; do
    case "$name" in
      *.json)
        if unzip -p "$zip_path" "$name" | grep -q '"api_key"'; then
          echo "api_key in $name inside $zip_path" >&2
          exit 1
        fi
        ;;
    esac
  done <<< "$names"
}

mkdir -p "$out"
written=()

plugin_stage="$stage/plugin"
mkdir -p "$plugin_stage/kindleanki.koplugin"
cp "$root/plugin/kindleanki.koplugin/"*.lua "$plugin_stage/kindleanki.koplugin/"
cp "$root/plugin/kindleanki.koplugin/LICENSE" "$plugin_stage/kindleanki.koplugin/"
# The browser import page (:8767) is served from the plugin's own web/.
cp -R "$root/plugin/kindleanki.koplugin/web" "$plugin_stage/kindleanki.koplugin/"
plugin_zip="$out/kindleanki.koplugin-v${version}.zip"
rm -f "$plugin_zip"
( cd "$plugin_stage" && zip -r "$plugin_zip" kindleanki.koplugin )
fail_if_forbidden "$plugin_zip"
if ! unzip -Z -1 "$plugin_zip" | grep -qx 'kindleanki.koplugin/web/index.html'; then
  echo "web/ missing from $plugin_zip" >&2
  exit 1
fi
written+=("$plugin_zip")

# Syncing without Anki elsewhere, built by scripts/build-kindle-engine.sh.
# One from an earlier run is not this version's.
engine="$root/dist/kindle-anki-engine-kindle"
engine_zip="$out/kindle-anki-engine-v${version}.zip"
rm -f "$engine_zip"
if [ -f "$engine" ]; then
  mkdir -p "$stage/engine/kindle-anki/engine"
  cp "$engine" "$stage/engine/kindle-anki/engine/kindle-anki-engine"
  cp "$root/plugin/kindleanki.koplugin/LICENSE" "$root/kindle-engine/README.md" "$stage/engine/kindle-anki/engine/"
  ( cd "$stage/engine" && zip -r "$engine_zip" kindle-anki )
  written+=("$engine_zip")
else
  echo "no dist/kindle-anki-engine-kindle: the sync engine is left out" >&2
fi

# The computer converter is the same browser page as one offline HTML file;
# the Tk app and its macOS/Windows builds are no longer released.
html="$out/Kindle-Anki-converter-v${version}.html"
python3 "$root/packaging/build_standalone_html.py" "$html" >/dev/null
if grep -qE '<script[^>]*[[:space:]]src=' "$html"; then
  echo "external script in $html" >&2
  exit 1
fi
written+=("$html")
rm -f "$out/Kindle-Anki-converter-v${version}.zip" \
  "$out/Kindle-Anki-Import-macOS-v${version}.zip" \
  "$out/Kindle-Anki-Import-windows-v${version}.zip"

addon_version="$(sed -n 's/.*"human_version": *"\([^"]*\)".*/\1/p' "$root/anki-addon/kindle_anki_sync/manifest.json")"
addon="$out/kindle-anki-sync-v${addon_version}.ankiaddon"
python3 "$root/packaging/build_anki_addon.py" "$addon" >/dev/null
fail_if_forbidden "$addon"
written+=("$addon")

# An Android app can only be updated by one signed with the same key, so an
# unsigned or debug build never lands in dist/release/.
app_version="$(sed -n "s/.*versionName *[= ] *['\"]\([^'\"]*\)['\"].*/\1/p" "$root/android/app/build.gradle")"
apk="$out/Kindle-Anki-Android-v${app_version}.apk"
rm -f "$apk"
if [[ -n "${KINDLE_ANKI_KEYSTORE:-}" ]]; then
  ( cd "$root/android" && ./gradlew --quiet testDebugUnitTest assembleRelease )
  cp "$root/android/app/build/outputs/apk/release/app-release.apk" "$apk"
  written+=("$apk")
else
  echo "Android app left out: KINDLE_ANKI_KEYSTORE is not set (see android/README.md)."
fi

echo "Wrote:"
printf '%s\n' "${written[@]##*/}"
