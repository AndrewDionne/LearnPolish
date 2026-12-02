#!/usr/bin/env python3
"""Build a compact offline map from one explicitly selected Geofabrik archive.

Map data only, ODbL 1.0; no curriculum, learner data, map tiles or runtime service.
Run outside the app build. Clip all geometry to the existing regional boundary.
"""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import tempfile
import zipfile

# Same source extent and local projection as the original 812-vertex map.
BOUNDS = (19.2592, 51.0131, 23.1284, 53.4809)
SOURCE_URL = "https://download.geofabrik.de/europe/poland/mazowieckie-261101-free.shp.zip"
LICENSE = "https://opendatacommons.org/licenses/odbl/1-0/"
MAX_BYTES = 8_000_000
ROAD_CLASSES = {
    "highway": ("motorway", "motorway_link", "trunk", "trunk_link"),
    "primary": ("primary", "primary_link", "secondary", "secondary_link"),
    "local": ("tertiary", "tertiary_link"),
}


def sha256_file(path):
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def compact_coords(coords, width, height):
    points = []
    for x, y, *_ in coords:
        p = [round(max(0, min(width, x)), 1), round(max(0, min(height, y)), 1)]
        if not points or p != points[-1]:
            points.append(p)
    return points


def pieces(geom, kind):
    if geom.is_empty:
        return
    if geom.geom_type == kind:
        yield geom
    elif geom.geom_type in ("GeometryCollection", "MultiPolygon", "MultiLineString"):
        for member in geom.geoms:
            yield from pieces(member, kind)


def build(archive, base):
    # Import GIS dependencies only for actual map preparation, not iOS builds.
    import numpy as np
    import pyogrio
    from shapely import make_valid, union_all, line_merge
    from shapely.geometry import Polygon
    from shapely.ops import transform

    width, height = base["width"], base["height"]
    if base["regionID"] != "mazowieckie" or width != 1000 or height != 1041.7:
        raise ValueError("Unexpected base map; do not silently reproject existing destination points")
    boundary = make_valid(Polygon(
        [(p["x"], p["y"]) for p in base["rings"][0]],
        [[(p["x"], p["y"]) for p in ring] for ring in base["rings"][1:]]))
    xmin, ymin, xmax, ymax = BOUNDS
    def project(x, y, z=None):
        return ((np.asarray(x) - xmin) * width / (xmax - xmin),
                (ymax - np.asarray(y)) * height / (ymax - ymin))

    def geometries(layer, classes, kind):
        # Read only requested feature classes and the geometry from the public
        # extract. No contributor information, addresses or building IDs.
        pattern = rf"(?:^|/)gis_osm_{layer}_free_\d+\.shp$"
        matches = [name for name in names if re.search(pattern, name)]
        if not matches:
            raise ValueError("Source archive lacks expected layer: " + layer)
        clause = None
        if classes:
            clause = "fclass IN (" + ",".join("'" + c + "'" for c in classes) + ")"
        for name in sorted(matches):
            # GDAL virtual ZIP filesystem; no extractall or unsafe member paths.
            frame = pyogrio.read_dataframe(
                f"/vsizip/{archive.resolve()}/{name}",
                columns=["fclass"], where=clause)
            if frame.crs is None:
                raise ValueError("Missing source coordinate reference system")
            if frame.crs.to_epsg() != 4326:
                frame = frame.to_crs("EPSG:4326")
            for geometry in frame.geometry:
                if geometry is None or geometry.is_empty:
                    continue
                converted = transform(project, geometry)
                if not converted.is_valid:
                    converted = make_valid(converted)
                clipped = converted.intersection(boundary)
                yield from pieces(clipped, kind)

    def lines(layer, classes, tolerance, minimum):
        # Join road segments of each visual class before simplification, so
        # tiny source way fragments do not disappear solely because of IDs.
        raw = list(geometries(layer, classes, "LineString"))
        if not raw:
            raise ValueError("Empty line layer: " + layer + str(classes))
        merged = line_merge(union_all(raw))
        result = []
        for line in pieces(merged, "LineString"):
            if line.length < minimum:
                continue
            simplified = line.simplify(tolerance, preserve_topology=True)
            points = compact_coords(simplified.coords, width, height)
            if len(points) >= 2:
                result.append(points)
        return sorted(result, key=lambda a: (a[0], a[-1], len(a), a))

    def areas(layer, classes, tolerance, minimum):
        raw = list(geometries(layer, classes, "Polygon"))
        if not raw:
            raise ValueError("Empty area layer: " + layer + str(classes))
        # Filter insignificant patches first; merge adjacent visible areas.
        union = union_all([g for g in raw if g.area >= minimum / 4])
        result = []
        for polygon in pieces(union, "Polygon"):
            if polygon.area < minimum:
                continue
            simplified = polygon.simplify(tolerance, preserve_topology=True)
            for part in pieces(simplified, "Polygon"):
                rings = [compact_coords(r.coords, width, height)
                         for r in [part.exterior, *part.interiors]]
                rings = [r for r in rings if len(r) >= 4 and r[0] == r[-1]]
                if rings:
                    result.append(rings)
        return sorted(result, key=lambda a: (a[0][0], len(a[0]), a))

    with zipfile.ZipFile(archive) as z:
        names = z.namelist()
    if any(n.startswith("/") or ".." in Path(n).parts for n in names):
        raise ValueError("Unsafe member path in map archive")
    roads = {name: lines("roads", classes, 0.45, 0.7)
             for name, classes in ROAD_CLASSES.items()}
    document = {
        "schemaVersion": 1, "regionID": "mazowieckie",
        "width": width, "height": height,
        "sourceURL": SOURCE_URL,
        "sourceSHA256": sha256_file(archive),
        "attribution": "© OpenStreetMap contributors; processed by Geofabrik",
        "license": LICENSE,
        "roads": roads,
        "forests": areas("landuse_a", ("forest",), 0.65, 1.8),
        "settlements": areas("landuse_a", ("residential", "industrial", "commercial", "retail"), 0.5, 1.0),
        "waterways": lines("waterways", ("river", "canal"), 0.45, 1.0),
        "water": areas("water_a", None, 0.45, 0.65),
    }
    for key in ("forests", "settlements", "waterways", "water"):
        if not document[key]:
            raise ValueError("No visible map features: " + key)
    if not all(roads.values()):
        raise ValueError("Missing road class")
    return document


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", required=True, type=Path)
    parser.add_argument("--base", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    if args.archive.name != "mazowieckie-261101-free.shp.zip":
        raise SystemExit("Use the dated public source archive; do not silently substitute latest.")
    if not 100_000_000 <= args.archive.stat().st_size <= 1_000_000_000:
        raise SystemExit("Unexpected source archive size")
    document = build(args.archive, json.loads(args.base.read_text()))
    content = (json.dumps(document, ensure_ascii=False, separators=(",", ":"), allow_nan=False) + "\n").encode()
    if len(content) > MAX_BYTES:
        raise SystemExit(f"Map budget exceeded: {len(content)} bytes; adjust generalization explicitly")
    with args.output.open("xb") as stream:
        stream.write(content)
    print(json.dumps({"status": "MAZOWIECKIE_DETAIL_PREPARED", "bytes": len(content),
                      "sourceSHA256": document["sourceSHA256"],
                      "sha256": hashlib.sha256(content).hexdigest(),
                      "roads": {k: len(v) for k, v in document["roads"].items()},
                      **{k: len(document[k]) for k in ("forests", "settlements", "waterways", "water")}}))


if __name__ == "__main__":
    main()
