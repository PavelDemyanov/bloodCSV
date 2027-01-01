#!/bin/bash
# Keep the preview toolchain private to the build. Do not change the user's PATH or default compiler.
set -euo pipefail
version=0.0.30
sha=302e8fa1c7cdf15822870f8c4577eb7fd1f4796f06beedba6f545f2ac55007ed
root="$(cd "$(dirname "$0")/.." && pwd)"
dest="$root/.build/blood-$version"
if [[ -x "${BLOOD_BIN:-}" ]]; then
    bin="$(cd "$(dirname "$BLOOD_BIN")" && pwd)/$(basename "$BLOOD_BIN")"
elif [[ -x "$dest/blood" ]]; then
    bin="$dest/blood"
else
    mkdir -p "$dest"
    arch="blood-$version-macos-arm64"
    if [[ -n "${BLOOD_ARCHIVE:-}" ]]; then
        cp "$BLOOD_ARCHIVE" "$dest/kit.tar.gz"
    else
        curl --fail --location --retry 3 "https://github.com/anomalyco/blood/releases/download/v$version/$arch.tar.gz" -o "$dest/kit.tar.gz"
    fi
    (cd "$dest"; echo "$sha  kit.tar.gz" | shasum -a 256 -c - >&2; tar -xzf kit.tar.gz)
    bin="$dest/blood"
fi
"$bin" --version | grep -Fq "$version" || { echo "Expected Blood $version" >&2; exit 1; }
echo "$bin"
