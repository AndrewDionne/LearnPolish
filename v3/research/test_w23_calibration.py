import copy
import math
import unittest
from w23_calibration import prepare,run,inventory
from whistle_adapter_export import STATUS,DICTIONARY_SHA
from whistle_inference import REVISION,CAT_REVISION,WEIGHTS_SHA


def fixture():
    item={"id":"word:1","polish":"aba","english":"test","pronunciationSegments":{"segments":["a","ba"]}}
    manifest={"schemaVersion":1,"lessons":[{"items":[item]}]}
    target={"source_id":"word:1","polish":"aba","segments":["a","ba"],
            "review_status":"native_reviewed","review_receipt":"human-fixture",
            "variants":[{"phones":[{"token":"a","segments":[0]},
                                   {"token":"b","segments":[1]},
                                   {"token":"a","segments":[1]}]}]}
    targets={"schema_version":1,"status":"research_only","targets":[target]}
    take={"take_id":"one","speaker_id":"private-id","source_id":"word:1","split":"development",
          "review_status":"blind_adjudicated","provenance":"explicitly_consented","variant_index":0,
          "labels":["correct","error","uncertain"],"wav":"one.wav"}
    corpus={"schema":1,"sampling_protocol":"case_control","takes":[take]}
    return manifest,targets,corpus


class W23CalibrationTests(unittest.TestCase):
    def test_requires_human_review_and_disjoint_corpus(self):
        manifest,targets,corpus=fixture()
        self.assertEqual(len(prepare(manifest,targets,corpus)),1)
        for key,value in (("review_status","automatic"),("provenance","unconsented"),
                          ("variant_index",1),("labels",["correct"]),("wav","../one.wav")):
            changed=copy.deepcopy(corpus)
            changed["takes"][0][key]=value
            with self.assertRaises(ValueError): prepare(manifest,targets,changed)
        changed=copy.deepcopy(targets)
        changed["targets"][0]["review_status"]="draft"
        with self.assertRaises(ValueError): prepare(manifest,changed,corpus)
        changed=copy.deepcopy(corpus)
        changed["takes"].append({**changed["takes"][0],"take_id":"two","wav":"two.wav",
                                 "speaker_id":"other","split":"held_out"})
        with self.assertRaises(ValueError): prepare(manifest,targets,changed)

    def test_abstention_and_adapter_identity_never_become_learner_grade(self):
        manifest,targets,corpus=fixture()
        plan=prepare(manifest,targets,corpus)
        report=run(plan,{"":0,"a":1,"b":2},lambda _:None,
                   adapter="a"*64,target_digest="b"*64,protocol="case_control")
        self.assertEqual(report["counts"]["abstained_takes"],1)
        self.assertEqual(report["counts"]["uncertain_human_labels"],1)
        self.assertEqual(report["counts"]["labelled_phone_occurrences"],2)
        self.assertEqual(len(report["profiles"]),2)
        for profile in report["profiles"]:
            self.assertEqual(profile["adapter_sha256"],"a"*64)
            self.assertNotIn("tokenizer_sha256",profile)
            self.assertFalse(profile["production_enabled"])
            self.assertIsNone(profile["held_out"])
        matrix=[[math.log(.05),math.log(.9),math.log(.05)],
                [math.log(.05),math.log(.05),math.log(.9)],
                [math.log(.05),math.log(.9),math.log(.05)]]
        report=run(plan,{"":0,"a":1,"b":2},lambda _:matrix,
                   adapter="a"*64,target_digest="b"*64,protocol="case_control")
        self.assertEqual(report["counts"]["aligned_takes"],1)
        self.assertNotIn("private-id",str(report))
        self.assertIsNone(report["learner_grade"])

    def test_exact_package_identity(self):
        meta={"model_revision":REVISION,"cat_revision":CAT_REVISION,
              "weights_sha256":WEIGHTS_SHA,"frontend":"raw_fbank_research_only",
              "tokenizer_verified":"false","learner_grade":"disabled","adapter_status":STATUS,
              "representation":"w23_hidden_frame_adapter","adapter_sha256":"a"*64,
              "dictionary_sha256":DICTIONARY_SHA,"human_error_labels":"false",
              "production_enabled":"false","blank_id":"0","phone_inventory_json":'["","a","b"]',
              "class_count":"3"}
        self.assertEqual(inventory(meta,"a"*64),{"":0,"a":1,"b":2})
        with self.assertRaises(ValueError): inventory(meta,"b"*64)
