#!/usr/bin/env python3
"""Associate genuine existing built-up polygons with the authored map towns.
No new geometry, no new data download and no invented urban outlines.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path
from shapely.geometry import Polygon

DETAIL_SHA = "678e8bbbe8d166c0b6868a7764253036e2ef172a0b13d0749d0ce36bec1e2c95"
SOURCE_SHA = "c61f68a7e4e2b8cab356407b40935e1d02f416df0bc70b166b2cd5f8e61e72e1"

def associate(detail, base):
    assert detail["regionID"] == base["regionID"] == "mazowieckie"
    assert detail["width"] == base["width"] == 1000
    assert detail["height"] == base["height"] == 1041.7
    seeds = base["destinations"] + base["branches"]
    names = [s["name"] for s in seeds]
    assert len(names) == len(set(names)) == 43
    groups = {name: [] for name in names}
    for idx, rings in enumerate(detail["settlements"]):
        p = Polygon(rings[0], rings[1:]).representative_point()
        seed = min(seeds, key=lambda s:
            (s["point"]["x"]-p.x)**2 + (s["point"]["y"]-p.y)**2)
        name = seed["name"]
        # Display grouping only. Larger urban areas get a wider capture
        # radius; other polygons remain dark passive background.
        radius = 32 if name == "Warszawa" else 18 if name == "Radom" else 11 if seed.get("milestone") else 7
        if math.hypot(seed["point"]["x"]-p.x, seed["point"]["y"]-p.y) <= radius:
            groups[name].append(idx)
    return groups

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--detail",type=Path,required=True)
    parser.add_argument("--base",type=Path,required=True)
    parser.add_argument("--output",type=Path,required=True)
    args = parser.parse_args()
    raw = args.detail.read_bytes()
    if len(raw) != 2454844 or hashlib.sha256(raw).hexdigest() != DETAIL_SHA:
        raise SystemExit("Unexpected atlas artifact identity")
    detail = json.loads(raw)
    if detail["sourceSHA256"] != SOURCE_SHA or len(detail["settlements"]) != 3687:
        raise SystemExit("Unexpected atlas source identity")
    groups = associate(detail,json.loads(args.base.read_text()))
    if sum(map(len,groups.values())) != 452 or groups["Łochów"] or len(groups["Warszawa"]) != 166:
        raise SystemExit("Footprint grouping drift; review before changing")
    output = {"schemaVersion":1,"detailSHA256":DETAIL_SHA,"towns":groups}
    with args.output.open("x",encoding="utf-8") as stream:
        json.dump(output,stream,ensure_ascii=False,separators=(",",":"))
        stream.write("\n")
    print("ATLAS_FOOTPRINTS_PREPARED 43 towns; 452 mapped polygons; 1 marker fallback")

if __name__ == "__main__":
    main()
