#!/usr/bin/env bash
# Build kindle-engine/ (Anki's own engine for syncing on the Kindle itself).
#
#   scripts/build-kindle-engine.sh [kindle|linux] [output file]
#
# "kindle" is 32-bit ARM and needs nothing from the system, so it should run on
# old and new firmware alike. "linux" is for the tests on an x86-64 PC.
# Needs rustup, protoc, zig 0.16, `cargo install cargo-zigbuild`, and libclang
# (Xcode's command line tools, or the package libclang-dev). The first build
# downloads Anki's source.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
KIND="${1:-kindle}"
OUT="${2:-$ROOT/dist/kindle-anki-engine-$KIND}"
RUST=1.99.0  # the one Anki pins
case "$KIND" in
    kindle) TARGET=armv7-unknown-linux-musleabi HEADERS=arm-linux-musl ;;
    linux) TARGET=x86_64-unknown-linux-musl HEADERS=x86_64-linux-musl ;;
    *) echo "usage: $0 [kindle|linux] [output file]" >&2; exit 2 ;;
esac

export RUSTUP_TOOLCHAIN="$RUST"
rustup toolchain install "$RUST" --profile minimal --no-self-update -t "$TARGET" >/dev/null 2>&1
if [ -z "${LIBCLANG_PATH:-}" ] && [ "$(uname)" = Darwin ]; then
    LIBCLANG_PATH="$(xcode-select -p)"
    for folder in "$LIBCLANG_PATH/usr/lib" "$LIBCLANG_PATH/Toolchains/XcodeDefault.xctoolchain/usr/lib"; do
        if [ -f "$folder/libclang.dylib" ]; then export LIBCLANG_PATH="$folder"; fi
    done
fi
LIB="$(zig env | sed -nE 's/^ *"?\.?lib_dir"? *[:=] *"([^"]*)".*/\1/p')"
export "BINDGEN_EXTRA_CLANG_ARGS_${TARGET//-/_}=-I$LIB/libc/include/$HEADERS -I$LIB/libc/include/generic-musl -I$LIB/include"

cd "$ROOT/kindle-engine"
cargo zigbuild --release --locked --target "$TARGET"
mkdir -p "$(dirname "$OUT")"
cp "${CARGO_TARGET_DIR:-target}/$TARGET/release/kindle-anki-engine" "$OUT"
ls -l "$OUT"
