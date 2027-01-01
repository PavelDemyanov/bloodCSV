"""Convert Natural Earth 1:50m GeoJSON to a small offline drawing layer.
Run with the path to the four upstream GeoJSON files. The app never downloads them.
https://www.naturalearthdata.com/about/terms-of-use/
"""
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])
result = {"source": "Natural Earth 1:50m"}

def layer(name):
    return json.loads((root / f"ne_50m_{name}.geojson").read_text())["features"]

def points(coords):
    flat = []
    for x, y, *_ in coords:
        xy = [round(x * 1000), round(y * 1000)]
        if flat[-2:] != xy:
            flat.extend(xy)
    return flat

for name, src in [("land", "land"), ("water", "lakes"), ("rivers", "rivers_lake_centerlines")]:
    shapes = []
    for feature in layer(src):
        geo = feature["geometry"]
        groups = geo["coordinates"]
        if geo["type"] == "Polygon":
            groups = [groups]
        if geo["type"] == "LineString":
            groups = [[groups]]
        if geo["type"] == "MultiLineString":
            groups = [[g] for g in groups]
        for poly in groups:
            paths = [points(p) for p in poly]
            paths = [p for p in paths if len(p) > 2]
            if not paths:
                continue
            xs = paths[0][::2]
            ys = paths[0][1::2]
            shapes.append([min(xs), min(ys), max(xs), max(ys), paths])
    result[name] = shapes

cities = []
for place in layer("populated_places_simple"):
    attrs = place["properties"]
    x, y = place["geometry"]["coordinates"][:2]
    cities.append([round(x*1000), round(y*1000), attrs["name"], attrs["pop_max"] or 0])
result["cities"] = sorted(cities, key=lambda city: -city[3])
path = Path(__file__).parent.parent / "Resources/Studio/earth.json"
path.write_text(json.dumps(result, ensure_ascii=False, separators=(",", ":")) + "\n")
