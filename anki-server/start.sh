#!/bin/sh
# Start a screen that a VNC viewer can open, then Anki on it.
set -eu
umask 077

if [ -z "${KINDLE_ANKI_ADDRESS:-}" ]; then
    echo "Set KINDLE_ANKI_ADDRESS in compose.yaml to this machine's address on the home network." >&2
    exit 1
fi
if ! mkdir -p /data/anki/addons21/kindle_anki_sync "$XDG_RUNTIME_DIR"; then
    echo "Cannot write to the data folder. Its owner must match 'user' in compose.yaml." >&2
    exit 1
fi

# Put this version of the add-on in place. user_files (paired devices, the
# record of entered reviews) and meta.json (settings) belong to the owner.
addon=/data/anki/addons21/kindle_anki_sync
for item in "$addon"/*; do
    case "${item##*/}" in
        user_files | meta.json) ;;
        *) rm -rf "$item" ;;
    esac
done
cp -R /opt/kindle-anki-sync/. "$addon"/

# The screen's password. VNC uses 8 characters at most.
password=/data/screen-password.txt
if [ ! -s "$password" ]; then
    python -c "import secrets; print(''.join(secrets.choice('abcdefghjkmnpqrstuvwxyz23456789') for _ in range(8)))" > "$password"
fi
head -n 1 "$password" | tigervncpasswd -f > /tmp/vnc-password

rm -f "/tmp/.X${DISPLAY#:}-lock"
Xtigervnc "$DISPLAY" -geometry 1100x750 -depth 24 -rfbport 5900 -localhost no \
    -SecurityTypes VncAuth -PasswordFile /tmp/vnc-password -AlwaysShared -desktop Anki &
tries=0
until [ -S "/tmp/.X11-unix/X${DISPLAY#:}" ]; do
    tries=$((tries + 1))
    if [ "$tries" -gt 50 ]; then
        echo "The screen did not start." >&2
        exit 1
    fi
    sleep 0.2
done
openbox &

# Anki saves and closes its collection when it is told to stop. If its window
# is closed instead, the container ends and Docker starts it again.
exec anki --base /data/anki
