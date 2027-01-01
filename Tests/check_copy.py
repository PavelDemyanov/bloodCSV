"""Cross-check a changed 100 MB document with the Python standard CSV implementation."""
import csv
import io
import sys
from pathlib import Path

directory = Path(sys.argv[1])
original = (directory / "orders-100.csv").read_bytes()
edited = max(directory.glob("roundtrip-*.csv"), key=lambda f: f.stat().st_mtime_ns).read_bytes()
at = original.rfind(b'01123421;')
assert at > 99_999_000 and original[:at] == edited[:at]
def parse_last(data):
    return next(csv.reader(io.StringIO(data[at:].decode("utf-8"), newline=""), delimiter=";", strict=True))

assert parse_last(edited) == parse_last(original)[:-1] + ['Принято; "кавычки"\r\nвторая строка']
with io.TextIOWrapper(io.BytesIO(edited), encoding="utf-8", newline="") as stream:
    for i, row in enumerate(csv.reader(stream, delimiter=";", strict=True)):
        assert len(row) == 8
        if i:
            assert row[0] == f"{i:08d}"
assert i == 1123421
print(f"Verified {i} records and header, {at} unchanged bytes and edited multiline field H1123421")
