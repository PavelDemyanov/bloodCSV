#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
# Blood rejects caches anywhere inside a Git worktree, including ignored directories.
cache_root="$(getconf DARWIN_USER_CACHE_DIR)"
export BLOOD_CACHE_DIR="${cache_root%/}/bloodCSV/compiler" BLOOD_OFFLINE=1
compiler="$(Scripts/blood-toolchain.sh)"
cd Engine
"$compiler" build bloodcsv --release --emit staticlib --emit-header ../.build/bloodCSVCore.h -o ../.build/libbloodCSV.a
touch ../.build/libbloodCSV.a
