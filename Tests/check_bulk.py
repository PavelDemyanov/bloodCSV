"""Independent whole-file price oracle, including quoted multiline fields."""
import csv
import sys
from pathlib import Path
from itertools import zip_longest

folder = Path(sys.argv[1])
mb = int(sys.argv[2])
old = folder / f"orders-{mb}.csv"
new = folder / f"price-{mb}-{sys.argv[3]}.csv"
count = 0
with old.open("r", encoding="utf-8", newline="") as a, new.open("r", encoding="utf-8", newline="") as b:
    before = csv.reader(a, delimiter=";", strict=True)
    after = csv.reader(b, delimiter=";", strict=True)
    assert next(before) == next(after)
    for count, (source, result) in enumerate(zip_longest(before, after), 1):
        assert source is not None and result is not None and len(source) == 8
        whole, frac = source[4].split(",")
        cents = (int(whole + frac) * 9 + 4) // 8
        source[4] = f"{cents // 100},{cents % 100:02d}"
        assert result == source, (count, source, result)
print(f"Verified {count:,} rewritten prices and all {count*7:,} other fields, including multiline text")
