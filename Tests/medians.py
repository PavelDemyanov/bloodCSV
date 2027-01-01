"""Summarize timings from the benchmark and the AppKit series, excluding the first UI document."""
import csv
from pathlib import Path
import re
from statistics import median
import sys

folder = Path(sys.argv[1])
with (folder / "core.csv").open(newline="") as stream:
    core = list(csv.DictReader(stream))
lines = (folder / "interface.txt").read_text().splitlines()
timings = [list(map(float, re.findall(r"\d+(?:\.\d+)?", line.replace("80 random jumps", "jumps").replace("p50", "p").replace("p95", "q"))))
           for line in lines if line.startswith("UI ")]
assert len(timings) == 16 and all(len(row) == 10 for row in timings)
assert timings[0][1] == 100
print("First UI document (100 MB)", timings[0][3], "ms")
cols = ["size_MB", "data_rows", "ui_open_ms", "ui_last_row_ms", "ui_edit_ms",
        "ui_jump_p50_ms", "ui_jump_p95_ms", "ui_find_end_ms", "process_RSS_MB",
        "core_open_ms", "core_find_end_ms", "core_moscow_ms", "core_digit_ms", "core_save_ms", "core_reopen_ms"]
rows = []
for mb in [30, 50, 100]:
    batch = [r for r in core if int(r["size_MB"]) == mb]
    ui = [r for r in timings[1:] if r[1] == mb]
    assert len(batch) == 7 and len(ui) == 5
    count = int(batch[0]["rows"])
    assert all(r[2] == count for r in ui)
    ms = [median(r[i] for r in ui) for i in range(3, 10)]
    ms.extend(median(float(r[c]) for r in batch) for c in
              ["open_ms", "find_end_ms", "find_moscow_ms", "find_digit_ms", "save_ms", "reopen_ms"])
    rows.append([mb, count, *ms])
with (folder / "medians.csv").open("w", newline="") as stream:
    csv.writer(stream).writerows([cols, *rows])
print((folder / "medians.csv").read_text())
