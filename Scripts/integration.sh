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
        edit|history|values|association|english|store-en|store-ru|preferences|pinch|large|series|roundtrip|repeat|panels|scroll|bulk-30|bulk-50|bulk-100|quick-nav|quick-count) ;;
        quick|quick-keys|quick-find|studio|studio-light|studio-log|studio-log-light|studio-detail|studio-options|studio-cancel|studio-layout|studio-tools|studio-tools-light|studio-variants|studio-files)
            if [[ ! -s "$PK_FIXTURES/Telemetry.csv" ]]; then
                python3 Tests/telemetry.py "$PK_FIXTURES"
            fi ;;
        matrix)
            if [[ ! -s "$PK_FIXTURES/short.csv" ]]; then
                python3 Tests/fixtures.py "$PK_FIXTURES" --extended
            fi ;;
        *) echo "Unsupported integration mode: $run" >&2; exit 1 ;;
    esac
    bulk_id="$(uuidgen)"
    primary=ru
    if [[ "$run" == english || "$run" == store-en ]]; then primary=fr-CA; fi
    PK_PRIMARY="$primary" PK_MODE="$run" PK_BULK_ID="$bulk_id" ".build/bloodCSV Tests.app/Contents/MacOS/bloodCSV"
    if [[ "$run" == bulk-* ]]; then python3 Tests/check_bulk.py "$PK_FIXTURES" "${run#bulk-}" "$bulk_id"; fi
    if [[ "$run" == roundtrip ]]; then python3 Tests/check_copy.py "$PK_FIXTURES"; fi
done
