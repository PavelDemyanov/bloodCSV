"""Make a fictional log with a track, missing readings, a time gap and a spike."""
import csv
import datetime as dt
import math
from pathlib import Path

target = Path(__file__).resolve().parents[1] / "Resources" / "Журнал.csv"
start = dt.datetime(2026, 9, 8, 11, 45, 28)
distance = 0.0
with target.open("w", newline="", encoding="utf-8") as file:
    rows = csv.writer(file, lineterminator="\n")
    rows.writerow(["Date", "Speed", "GPS Speed", "Voltage", "Current", "Power", "Battery level",
                   "PWM", "Temperature", "Total mileage", "Latitude", "Longitude"])
    for i in range(1200):
        time = i - int(i == 425) + 10 * int(i > 695)
        timestamp = (start + dt.timedelta(seconds=time)).strftime("%d.%m.%Y %H:%M:%S.000")
        speed = 16.4 + 4.3 * math.sin(i / 29) + 1.7 * math.sin(i / 4) + 2.8 * math.sin(i / 52)
        distance += speed / 3.6
        angle = distance / 850
        voltage = 230.64 if i == 4 else 232 - 1.6 * math.sin(i/50) - 0.004 * i - .045 * speed
        current = 1.2 + 3.4 * math.sin(i/6) + 1.8 * math.sin(i/16)
        latitude = 55.74 + .007 * math.sin(angle) + .0013 * math.sin(angle * 3)
        longitude = 37.63 + .013 * math.cos(angle) - .0015 * math.cos(angle * 2)
        rows.writerow([timestamp, "" if i in (11, 12, 340, 661, 662, 663) else f"{speed:.2f}",
                       f"{speed + .4 * math.cos(i / 8):.2f}" if i % 3 == 0 else "",
                       f"{voltage:.2f}", f"{current:.2f}", round(voltage * current), 98 - i // 115,
                       f"{speed * .6:.1f}", "74.0" if i == 510 else f"{26 + 5 * math.sin(i/420):.1f}",
                       f"{172 + distance/1000:.3f}", f"{latitude:.6f}", f"{longitude:.6f}"])
