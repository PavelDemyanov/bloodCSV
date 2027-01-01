#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/build.sh --tests
export PK_FIXTURES="${PK_FIXTURES:-$PWD/.build/fixtures}"
mkdir -p "$PK_FIXTURES"
if [[ ! -s "$PK_FIXTURES/orders-100.csv" || ! -s "$PK_FIXTURES/orders-30.csv" || ! -s "$PK_FIXTURES/orders-50.csv" ]]; then
    python3 Tests/fixtures.py "$PK_FIXTURES"
fi
if [[ $# -eq 0 ]]; then set -- edit large roundtrip; fi
for run in "$@"; do
    case "$run" in
        edit|history|large|series|roundtrip|repeat|panels|scroll) ;;
        matrix)
            if [[ ! -s "$PK_FIXTURES/short.csv" ]]; then
                python3 Tests/fixtures.py "$PK_FIXTURES" --extended
            fi ;;
        *) echo "Unsupported integration mode: $run" >&2; exit 1 ;;
    esac
    PK_MODE="$run" ".build/bloodCSV Tests.app/Contents/MacOS/bloodCSV"
    if [[ "$run" == roundtrip ]]; then python3 Tests/check_copy.py "$PK_FIXTURES"; fi
done
