#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
python3 Tests/localization.py
# Blood rejects caches anywhere inside a Git worktree, including ignored directories.
cache_root="$(getconf DARWIN_USER_CACHE_DIR)"
export BLOOD_CACHE_DIR="${cache_root%/}/bloodCSV/compiler" BLOOD_OFFLINE=1
compiler="$(Scripts/blood-toolchain.sh)"
export BLOOD_BIN="$compiler"
(
    cd Engine
    "$compiler" check
    "$compiler" lint
    "$compiler" test --release
)
Scripts/native.sh tests
.build/spec
Scripts/native.sh studio
.build/studio
Scripts/native.sh oracle
python3 Tests/oracle.py
if [[ "${1:-}" == '--sanitize' ]]; then
    xcrun clang++ -arch arm64 -std=c++20 -O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer \
        -I.build -ISource Tests/Spec.cpp Source/*.cpp .build/libbloodCSV.a -licucore -liconv -o .build/spec-san
    .build/spec-san
    xcrun clang++ -arch arm64 -std=c++20 -O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer \
        -I.build -ISource Tests/StudioSpec.cpp Source/*.cpp .build/libbloodCSV.a -licucore -liconv -o .build/studio-san
    .build/studio-san
fi
