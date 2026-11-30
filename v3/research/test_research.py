"""Synthetic regression fixtures. Never acoustic accuracy or physical latency evidence."""
import copy
import unittest

from ctc_alignment import self_test
from dictionary_coverage import audit, dictionary
from phonetic_targets import validate
from paired_benchmark import summarize


def source():
    return {"schemaVersion": 1, "lessons": [{"items": [
        {"id": "fixture-a", "polish": "Tak", "english": "Yes",
         "pronunciationSegments": {"segments": ["Tak"]}},
        {"id": "fixture-b", "polish": "Dzień dobry", "english": "Good morning",
         "pronunciationSegments": {"segments": ["Dzień", " ", "do", "bry"]}},
        {"id": "fixture-c", "polish": "2", "english": "Two"}
    ]}]}


def targets():
    return {"schema_version": 1, "status": "research_only", "targets": [
        {"source_id": "fixture-a", "polish": "Tak", "segments": ["Tak"],
         "review_status": "draft", "variants": [{"phones": [
             {"token": "t", "segments": [0]}, {"token": "a", "segments": [0]},
             {"token": "k", "segments": [0]}], "stressed_segments": [0]}]}
    ]}


def records():
    probe = {"status": "RESEARCH_ONLY", "learner_grade": None, "load_ms": 1000,
             "runs": [{"total_ms": 500, "evidence": [{"token": 1}]},
                      {"total_ms": 60, "evidence": []},
                      {"total_ms": 80, "evidence": []}]}
    return [{"take_id": key, "speaker_id": speaker, "lexical_target": word,
             "split": split, "sample_class": "native", "provenance": "licensed_public",
             "probes": {"local": copy.deepcopy(probe), "comparison": None}}
            for key, speaker, word, split in [
                ("a", "synthetic-a", "tak", "development"),
                ("b", "synthetic-b", "nie", "held_out")]]


class ResearchTests(unittest.TestCase):
    def test_alignment(self):
        self_test()

    def test_dictionary_coverage_and_alternatives(self):
        entries = dictionary("tak\tt a k\ntak\tt a g\ndzień\td͡ʑ ɛ ɲ\ndobry\td ɔ b r ɨ\n")
        result = audit(source(), entries)
        self.assertEqual(result["dictionary_covered"], 2)
        self.assertEqual(result["native_reviewed"], 0)
        self.assertEqual(len(result["items_detail"][0]["words"][0]["alternatives"]), 2)
        self.assertEqual(result["items_detail"][2]["status"], "unmapped")
        self.assertEqual(audit(source(), dictionary("tak\tt a k"))["dictionary_covered"], 1)

    def test_upstream_mfa_nonlexical_entries_are_excluded(self):
        entries = dictionary("<unk>\tspn\n<sil>\tsil\n123\tj e d e n\nfoo-bar\tf u b a r\ntak\tt a k", upstream_mfa=True)
        self.assertEqual(dict(entries), {"tak": {("t", "a", "k")}})
        with self.assertRaises(ValueError):
            dictionary("tak\t", upstream_mfa=True)

    def test_dictionary_invalid_and_source_drift(self):
        with self.assertRaises(ValueError):
            dictionary("tak\t0.9\tt a k")
        with self.assertRaises(ValueError):
            dictionary("tak\t")
        bad = source()
        bad["lessons"][0]["items"][1]["id"] = "fixture-a"
        with self.assertRaises(ValueError):
            audit(bad, dictionary("tak\tt a k"))

    def test_target_review_and_variants(self):
        draft = targets()
        self.assertEqual(validate(source(), draft)["native_reviewed"], 0)
        draft["targets"][0]["review_status"] = "native_reviewed"
        with self.assertRaises(ValueError):
            validate(source(), draft)
        draft["targets"][0]["review_receipt"] = "synthetic-fixture-only"
        self.assertEqual(validate(source(), draft)["native_reviewed"], 1)
        self.assertIsNone(validate(source(), draft)["learner_grade"])
        draft["targets"][0]["variants"].append(copy.deepcopy(draft["targets"][0]["variants"][0]))
        with self.assertRaises(ValueError):
            validate(source(), draft)

    def test_reject_phone_mapping_and_wrong_source(self):
        bad = targets()
        bad["targets"][0]["segments"] = ["Ta", "k"]
        with self.assertRaises(ValueError):
            validate(source(), bad)
        bad = targets()
        bad["targets"][0]["variants"][0]["phones"][0]["segments"] = [1]
        with self.assertRaises(ValueError):
            validate(source(), bad)

    def test_paired_summary_includes_missing_and_separates_warm(self):
        result = summarize(records())
        self.assertFalse(result["quality_calibrated"])
        self.assertIsNone(result["learner_grade"])
        groups = result["groups"]
        local = next(x for x in groups if x["engine"] == "local")
        missing = next(x for x in groups if x["engine"] == "comparison")
        self.assertEqual(local["warm_take_median_ms_p50"], 60)
        self.assertEqual(local["first_run_ms_p50"], 500)
        self.assertEqual(local["load_ms_p50"], 1000)
        self.assertEqual(missing["takes"], 1)
        self.assertEqual(missing["first_run_alignment_available"], 0)
        self.assertIsNone(missing["warm_take_median_ms_p50"])
        self.assertNotIn("speaker_id", str(result))

    def test_reject_leakage_and_invalid_evidence(self):
        for field, value in [("speaker_id", "synthetic-a"), ("lexical_target", "TAK"),
                             ("lexical_target", "tak proszę"),
                             ("provenance", "unapproved")]:
            bad = records()
            bad[1][field] = value
            with self.assertRaises(ValueError):
                summarize(bad)
        bad = records()
        bad[1]["probes"].pop("comparison")
        with self.assertRaises(ValueError):
            summarize(bad)
        bad = records()
        bad[0]["probes"]["local"]["runs"][0]["total_ms"] = float("nan")
        with self.assertRaises(ValueError):
            summarize(bad)


if __name__ == "__main__":
    unittest.main()
