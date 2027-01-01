#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ! -s .build/libbloodCSV.a || ! -s .build/bloodCSVCore.h || Scripts/core.sh -nt .build/libbloodCSV.a ]] || [[ -n "$(find Engine -type f -name '*.blood' -newer .build/libbloodCSV.a -print -quit)" ]]; then
    Scripts/core.sh
fi
export MACOSX_DEPLOYMENT_TARGET=15.0
flags=(-arch arm64 -std=c++20 -O3 -gline-tables-only "-fdebug-prefix-map=$PWD=." -fvisibility=hidden -Wall -Wextra -Wno-unused-parameter -fno-omit-frame-pointer -I.build -ISource -MMD)
objects=()
pids=()
for file in Source/*.cpp; do
    obj=".build/$(basename "$file").o"
    objects+=("$obj")
    if [[ ! -e "$obj" || "$file" -nt "$obj" || .build/bloodCSVCore.h -nt "$obj" || -n "$(find Source -name '*.hpp' -newer "$obj" -print -quit)" || Scripts/native.sh -nt "$obj" ]]; then
        xcrun clang++ "${flags[@]}" -c "$file" -o "$obj" &
        pids+=("$!")
    fi
done
if [[ ${#pids[@]} -gt 0 ]]; then
    for pid in "${pids[@]}"; do wait "$pid"; done
fi
if [[ "${1:-}" == tests ]]; then
    xcrun clang++ "${flags[@]}" Tests/Spec.cpp "${objects[@]}" .build/libbloodCSV.a -licucore -liconv -o .build/spec
elif [[ "${1:-}" == studio ]]; then
    xcrun clang++ "${flags[@]}" Tests/StudioSpec.cpp "${objects[@]}" .build/libbloodCSV.a -licucore -liconv -o .build/studio
elif [[ "${1:-}" == oracle ]]; then
    xcrun clang++ "${flags[@]}" Tests/Oracle.cpp "${objects[@]}" .build/libbloodCSV.a -licucore -liconv -o .build/oracle
elif [[ "${1:-}" == bench ]]; then
    xcrun clang++ "${flags[@]}" Tests/Benchmark.cpp "${objects[@]}" .build/libbloodCSV.a -licucore -liconv -o .build/benchmark
fi
