#!/bin/sh
# Gets the beam.com of the project (https://github.com/sntran/BEAM.com):
# Erlang/OTP and Elixir in one file. CI, the build for Cloudflare Workers
# (scripts/edge-com.sh) and CONTRIBUTING.md use it.
#
#   npm ci
#   export PATH="$(sh scripts/beam-com.sh):$PATH"
#
# package.json names the version, and it is the only place: the npm package
# beam.com has the runtime of the Worker (worker.js), and the version and
# the SHA-256 of its beam.com. So the two are always of the same release.
#
# The script downloads the file of the release one time to the cache of the
# user, checks its SHA-256, and makes the links mix.com and iex.com. It
# prints the directory of the file.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
RELEASE=$ROOT/node_modules/beam.com/runtime/release.json
if [ ! -f "$RELEASE" ]; then
    echo "scripts/beam-com.sh: run npm ci first: $RELEASE is not there." >&2
    exit 1
fi
field() { sed -n "s/.*\"$1\": *\"\([^\"]*\)\".*/\1/p" "$RELEASE"; }
VERSION=$(field version)
SHA256=$(field sha256)
if [ -z "$VERSION" ] || [ -z "$SHA256" ]; then
    echo "scripts/beam-com.sh: run npm ci again: $RELEASE is damaged." >&2
    exit 1
fi

sha256() {
    if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1
}

DIR=${XDG_CACHE_HOME:-$HOME/.cache}/diy/beam.com-$SHA256
if [ ! -x "$DIR/beam.com" ]; then
    mkdir -p "$DIR"
    PART=$DIR/beam.com.$$
    trap 'rm -f "$PART"' EXIT
    curl -fsSL --retry 3 -o "$PART" \
        "https://github.com/sntran/BEAM.com/releases/download/v$VERSION/beam.com"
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
