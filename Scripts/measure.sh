#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PK_FIXTURES="${PK_FIXTURES:-$PWD/.build/fixtures}"
unset PK_CAPTURE
mkdir -p "$PK_FIXTURES" .build/logs
if [[ ! -s "$PK_FIXTURES/orders-100.csv" || ! -s "$PK_FIXTURES/orders-30.csv" || ! -s "$PK_FIXTURES/orders-50.csv" ]]; then
    python3 Tests/fixtures.py "$PK_FIXTURES"
fi
Scripts/native.sh bench
.build/benchmark "$PK_FIXTURES" >.build/logs/core.csv 2>.build/logs/tasks.txt
cat .build/logs/tasks.txt
Scripts/integration.sh series | tee .build/logs/interface.txt
python3 Tests/medians.py .build/logs
if [[ "${1:-}" == "--bulk" ]]; then
    Scripts/integration.sh bulk-30 bulk-50 bulk-100 | tee .build/logs/bulk.txt
fi
