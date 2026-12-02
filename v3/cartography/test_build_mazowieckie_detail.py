"""Small actual GIS/ZIP contract. Synthetic geometry is never bundled."""
import json
from pathlib import Path
import tempfile
import unittest
import zipfile

import geopandas as gpd
from shapely.geometry import LineString, box

from build_mazowieckie_detail import build, BOUNDS, ROAD_CLASSES, compact_coords


class MapImportTests(unittest.TestCase):
    def test_real_shapefile_clip_merge_and_layer_contract(self):
        xmin,ymin,xmax,ymax = BOUNDS
        # The synthetic region spans a deliberately small part of the full
        # projection. Several source objects cross its edge.
        base = {"regionID":"mazowieckie","width":1000,"height":1041.7,
                "rings":[[{"x":x,"y":y} for x,y in
                         [(0,0),(1000,0),(1000,1041.7),(0,1041.7),(0,0)]]]}
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            def layer(name, tags, geometry):
                gpd.GeoDataFrame({"fclass":tags},geometry=geometry,crs="EPSG:4326").to_file(
                    root / f"gis_osm_{name}_free_1.shp", engine="pyogrio")
            lines = [
                LineString([(xmin-0.1,52),(20,52),(21,52)]),
                LineString([(20,52.1),(21,52.1)]),
                LineString([(20,52.2),(21,52.2)]),
            ]
            layer("roads",["motorway","primary","tertiary"],lines)
            layer("landuse_a",["forest","residential"],
                  [box(xmin-0.1,52.3,20,52.5),box(20.3,52.3,20.5,52.5)])
            layer("waterways",["river"],[lines[0]])
            layer("water_a",["water"],[box(20.6,52.3,20.8,52.5)])
            archive = root / "test.zip"
            with zipfile.ZipFile(archive,"w",compression=zipfile.ZIP_DEFLATED) as z:
                for p in root.iterdir():
                    if p != archive:
                        z.write(p,p.name)
            doc = build(archive,base)
            self.assertEqual(set(doc["roads"]),set(ROAD_CLASSES))
            self.assertTrue(all(doc["roads"].values()))
            self.assertTrue(doc["forests"])
            self.assertTrue(doc["settlements"])
            self.assertTrue(doc["waterways"])
            self.assertTrue(doc["water"])
            self.assertEqual(len(doc["sourceSHA256"]),64)
            self.assertEqual(doc["roads"]["highway"][0][0][0],0.0)
            for polygon in doc["forests"]+doc["settlements"]+doc["water"]:
                for ring in polygon:
                    self.assertGreaterEqual(len(ring),4)
                    self.assertEqual(ring[0],ring[-1])
                    self.assertTrue(all(0<=x<=1000 and 0<=y<=1041.7 for x,y in ring))
            self.assertEqual(json.loads(json.dumps(doc)),doc)

    def test_rounding_deduplicates_and_bounds_points(self):
        self.assertEqual(compact_coords([(-0.2,0),(0,0),(1000.2,1041.8)],1000,1041.7),
                         [[0,0],[1000,1041.7]])


if __name__ == "__main__":
    unittest.main()
