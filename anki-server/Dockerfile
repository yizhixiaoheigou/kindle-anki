# The official Anki with our sync add-on, for a computer that is always on.
# Build from the repository root: see docs/ANKI_ON_NAS.md.
# Debian 13: older ones are too old for Qt on ARM.
FROM python:3.13-slim-trixie

# TigerVNC is the screen (it needs no monitor), openbox gives Anki's windows
# a frame, and the rest is what Anki's window toolkit (Qt) loads. The last
# line is needed on ARM only.
# DEBIAN_MIRROR and PIP_INDEX_URL: other places to download from, where the
# usual ones are slow. compose.yaml sets them.
ARG DEBIAN_MIRROR=http://deb.debian.org
RUN sed -i "s|http://deb.debian.org|${DEBIAN_MIRROR}|g" /etc/apt/sources.list.d/debian.sources \
    && apt-get update && apt-get install -y --no-install-recommends \
        tigervnc-standalone-server tigervnc-tools openbox fonts-noto-cjk tzdata locales \
        libasound2t64 libdbus-1-3 libegl1 libfontconfig1 libgl1 libglib2.0-0t64 libnss3 \
        libxcb-cursor0 libxcb-icccm4 libxcb-image0 libxcb-keysyms1 libxcb-randr0 \
        libxcb-render-util0 libxcb-shape0 libxcb-xinerama0 libxcb-xkb1 \
        libxcomposite1 libxdamage1 libxkbcommon-x11-0 libxkbfile1 libxrandr2 libxtst6 \
        libminizip1t64 libopus0 libsnappy1v5 libwebpmux3 \
    && localedef -i zh_CN -f UTF-8 zh_CN.UTF-8 \
    && rm -rf /var/lib/apt/lists/*

# aqt is Anki's desktop app, published by the Anki project on PyPI.
ARG ANKI_VERSION=26.11
ARG PIP_INDEX_URL=https://pypi.org/simple
RUN pip install --no-cache-dir "aqt[qt6]==${ANKI_VERSION}"

COPY anki-addon/ /build/anki-addon/
COPY tools/ /build/tools/
COPY packaging/build_anki_addon.py /build/packaging/
COPY plugin/kindleanki.koplugin/LICENSE /build/plugin/kindleanki.koplugin/
RUN python /build/packaging/build_anki_addon.py /build/sync.ankiaddon \
    && python -m zipfile -e /build/sync.ankiaddon /opt/kindle-anki-sync \
    && chmod -R a+rX /opt/kindle-anki-sync && rm -r /build
COPY anki-server/start.sh /usr/local/bin/start-anki
RUN chmod 755 /usr/local/bin/start-anki

# The container is the sandbox: Docker does not let Qt's browser part build
# its own inside.
# USER: Anki asks for a user name, and a bare number has none.
ENV USER=anki HOME=/data LANG=zh_CN.UTF-8 DISPLAY=:7 \
    XDG_RUNTIME_DIR=/tmp/runtime XDG_CACHE_HOME=/tmp/cache \
    ANKI_SOFTWAREOPENGL=1 QTWEBENGINE_DISABLE_SANDBOX=1 PYTHONUNBUFFERED=1
VOLUME /data
EXPOSE 8768 5900
HEALTHCHECK --interval=60s --timeout=10s --start-period=60s CMD ["python", "-c", \
    "import urllib.request as r; r.urlopen('http://127.0.0.1:8768/v1/info', timeout=8)"]
CMD ["start-anki"]
