#!/bin/sh
# Gets the beam.com of the project (https://github.com/sntran/BEAM.com):
# Erlang/OTP, Elixir and the WebAssembly runtime of the Worker, in one
# file. It is the only place that names the version. CI, the build for
# Cloudflare Workers (scripts/edge-com.sh) and CONTRIBUTING.md use it.
#
#   export PATH="$(sh scripts/beam-com.sh):$PATH"
#
# The script downloads the file one time to the cache of the user, checks
# its SHA-256, and makes the links mix.com and iex.com. It prints the
# directory of the file.
#
# The file is a kept build of BEAM.com (docs/BUILDING.md there, "A fixed
# version of a build"): the bytes of its URL never change. This one is
# main at dca31ba (2026-12-24): Erlang/OTP 29.2 and Elixir 1.20.5. The
# choices of the build are nifs-=bcrypt_elixir. To use a later main, get
# the build URL https://mkfifo.com/beam.com?nifs-=bcrypt_elixir, and
# write the month and the SHA-256 of its kept URL here.
set -eu
MONTH=202612
SHA256=21b57d008b42cee1352afcb0b53489a1d890348a9860bdd57390677d4885df46

sha256() {
    if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1
}

DIR=${XDG_CACHE_HOME:-$HOME/.cache}/diy/beam.com-$SHA256
if [ ! -x "$DIR/beam.com" ]; then
    mkdir -p "$DIR"
    PART=$DIR/beam.com.$$
    trap 'rm -f "$PART"' EXIT
    curl -fsSL --retry 3 -o "$PART" \
        "https://github.com/sntran/BEAM.com/releases/download/kept-$MONTH/beam-$SHA256.com"
    if [ "$(sha256 "$PART")" != "$SHA256" ]; then
        echo "scripts/beam-com.sh: the SHA-256 of beam.com is not $SHA256." >&2
        exit 1
    fi
    chmod +x "$PART"
    for tool in mix.com iex.com; do ln -sf beam.com "$DIR/$tool"; done
    # The last step: a file with this name is complete and checked.
    mv "$PART" "$DIR/beam.com"
fi
echo "$DIR"
