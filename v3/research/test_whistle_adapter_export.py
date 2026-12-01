import tempfile
from pathlib import Path
import unittest
from whistle_adapter_export import (validate,private_destination,REVISION,CAT_REVISION,
    WEIGHTS_SHA,DATASET_REVISION,DICTIONARY_SHA,STATUS)

def fixture():
    c=3
    return {"schema":1,"status":STATUS,"production_enabled":False,"learner_grade":None,
            "provenance":{"base_model_revision":REVISION,"cat_revision":CAT_REVISION,
                "weights_sha256":WEIGHTS_SHA,"dataset_revision":DATASET_REVISION,
                "dictionary_sha256":DICTIONARY_SHA,"human_error_labels":False,
                "base_training_overlap_unknown":True,"production_enabled":False,"learner_grade":None,
                "torch_version":"2.6.0","epochs":60,"seed":4107,
                **{x:"a"*64 for x in ("archive_sha256","splits_sha256","dev_archive_sha256","manifest_sha256")}},
            "phones":["","a","b"],"mean":[0.0]*512,"std":[1.0]*512,
            "weight1":[0.0]*(512*128),"bias1":[0.0]*128,
            "weight2":[0.0]*(128*c),"bias2":[0.0]*c,
            "synthetic_probes":[{"hidden":[0.0]*512,"log_probabilities":[-1.0986123]*c} for _ in range(3)]}

class AdapterExportTests(unittest.TestCase):
    def test_strict_identity_dimensions_and_no_grading(self):
        for mutation in (lambda x:x.update(production_enabled=True),
                         lambda x:x["provenance"].update(dictionary_sha256="b"*64),
                         lambda x:x.update(phones=["","b","a"]),
                         lambda x:x["weight1"].pop(),
                         lambda x:x["std"].__setitem__(0,0),
                         lambda x:x["bias1"].__setitem__(0,float("nan"))):
            value=fixture()
            mutation(value)
            with self.assertRaises(ValueError): validate(value)
        self.assertEqual(validate(fixture())["phones"],["","a","b"])

    def test_output_is_new_external_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            p=Path(tmp)/"candidate.json"
            self.assertEqual(private_destination(p),p.resolve())
            p.write_text("{}")
            with self.assertRaises(ValueError): private_destination(p)
        with self.assertRaises(ValueError):
            private_destination(Path(__file__).resolve().parent/"candidate.json")
