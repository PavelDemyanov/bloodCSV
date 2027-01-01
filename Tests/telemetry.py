"""Synthetic wide log for regression tests. No readings from actual devices."""
import csv
import datetime
import math
import sys
from pathlib import Path

directory = Path(sys.argv[1])
directory.mkdir(parents=True, exist_ok=True)
headers = ['Date', 'Speed', 'GPS Speed', 'Voltage', 'Current', 'Power', 'Battery level', 'PWM',
           'Temperature', 'Total mileage', 'Latitude', 'Longitude']
headers.extend(f'Channel {i:02d}' for i in range(1, 52))
start = datetime.datetime(2026, 9, 8, 11, 45, 28)
with (directory / 'Telemetry.csv').open('w', encoding='utf-8', newline='') as stream:
    writer = csv.writer(stream, lineterminator='\n')
    writer.writerow(headers)
    for i in range(57879):
        date = start + datetime.timedelta(milliseconds=225 * i)
        speed = 16 + 6 * math.sin(i / 12)
        volts = 230.64 if i == 4 else 226 + (i % 800) / 100
        current = 2.4 * math.cos(i / 61)
        x = i / 270.0
        row = [date.strftime('%d.%m.%Y %H:%M:%S.%f')[:-3], f'{speed:.2f}' if i % 11 else '',
               '' if i % 8 else f'{speed * 1.03:.2f}', f'{volts:.2f}', f'{current:.2f}',
               round(volts * current), 98 - i % 3, f'{speed * .6:.1f}', f'{26 + i / 13000:.1f}',
               f'{125 + i / 1000:.2f}', f'{55.75 + .015 * math.sin(x):.6f}',
               f'{37.62 + .04 * math.cos(x):.6f}']
        writer.writerow(row + [str((i + 17 * j) % 512) if (j + i) % 5 else '' for j in range(51)])
