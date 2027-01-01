"""Build the English example from the same synthetic prices and durations as the Russian table."""
import csv
from datetime import datetime
from pathlib import Path

resources = Path(__file__).resolve().parents[1] / "Resources"
routes = r"""Emerald Lake|British Columbia|Kayaking|Meet at the boathouse
North Cascades|Washington|Hiking|Lake viewpoint
Mount Hood Loop|Oregon|Cycling|Helmet included
Big Sur Coast|California|Hiking|Clifftop picnic
Canyonlands|Utah|Cycling|Bring extra water
Grand Teton|Wyoming|Hiking|Two campsites
Clearwater River|Idaho|Rafting|Lunch provided
Lake Louise|Alberta|Hiking|Summit trail
Glacier Point|California|Hiking|View of Half Dome
San Juan Islands|Washington|Cycling|Ferry ticket included
Crater Lake|Oregon|Hiking|Meet at the visitor center
Howe Sound|British Columbia|Kayaking|Sea caves
Bear Lake|Colorado|Hiking|Easy pace
Lake Tahoe|Nevada|Cycling|Meet at 10:00
Skyline Trail|Alberta|Hiking|Base camp
Boulder Creek|Colorado|Hiking|Alternate trail available
Hoh Rain Forest|Washington|Guided walk|Group "West"
Columbia Gorge|Oregon|Kayaking|River launch; west shore
Granite Falls|Wyoming|Hiking|Cross the pass
Quiet Cove|British Columbia|Kayaking|Day one on the water\nEvening at camp
Golden Gate|California|Cycling|Bike rental included
Mount Rainier|Washington|Hiking|Paradise trailhead
Acadia Coast|Maine|Hiking|Local guide
Red Rock Canyon|Nevada|Hiking|Sunrise start""".splitlines()

with (resources / "Маршруты.csv").open(encoding="utf-8-sig", newline="") as src, \
     (resources / "Routes.csv").open("w", encoding="utf-8-sig", newline="") as dst:
    rows = csv.reader(src, delimiter=";")
    next(rows)
    out = csv.writer(dst, delimiter=";")
    out.writerow(["ID", "Route", "Region", "Start date", "Days", "Miles", "Group size",
                  "Price, USD", "Activity", "Notes"])
    for index, row in enumerate(rows):
        title, region, activity, notes = routes[index % len(routes)].split("|")
        date = datetime.strptime(row[3], "%d.%m.%Y").date()
        out.writerow([row[0], title, region, date.isoformat(), row[4], round(int(row[5]) * .6214),
                      row[6], int(row[7]) // 100, activity, notes.replace(r"\n", "\r\n")])
