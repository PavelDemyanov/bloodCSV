#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
export BLOOD_CACHE_DIR="$PWD/.build/cache"
export BLOOD_OFFLINE=1
compiler="$(Scripts/blood-toolchain.sh)"
cd Engine
"$compiler" build bloodcsv --release --emit staticlib --emit-header ../.build/bloodCSVCore.h -o ../.build/libbloodCSV.a
touch ../.build/libbloodCSV.a
