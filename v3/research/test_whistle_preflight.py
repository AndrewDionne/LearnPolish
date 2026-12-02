"""Tests for metadata and safe checkpoint inspection; no third-party weights."""
import unittest
from whistle_preflight import metadata


class MetadataTests(unittest.TestCase):
    def test_metadata_is_not_inferred(self):
        config = {"encoder": {"type": "example"}}
        hyper = {"batch": 1}
        self.assertEqual(metadata(config, hyper), {"config": config, "hyper_parameters": hyper})

    def test_reject_non_object_metadata(self):
        for config, hyper in (([], {}), ({}, []), (None, {})):
            with self.assertRaises(ValueError):
                metadata(config, hyper)


if __name__ == "__main__":
    unittest.main()
