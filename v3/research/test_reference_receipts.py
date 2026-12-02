"""Synthetic regression coverage for research-only receipt comparison."""
import copy
import unittest
from compare_reference_receipts import compare


def receipt():
    return {"status": "REAL_REFERENCE_SMOKE_RESEARCH_ONLY", "model_revision": "fixture",
            "human_labels": False, "learner_grade": None, "samples": [
        {"reference_text": "tak", "model_inference_ms": [900, 100, 120],
         "unreviewed_target_probes": {"tak": {"mean_phone_margin_range": [-1, 0]},
                                     "nie": {"mean_phone_margin_range": [-4, -3]}}},
        {"reference_text": "nie", "model_inference_ms": [500, 80, 100],
         "unreviewed_target_probes": {"nie": {"mean_phone_margin_range": None},
                                     "tak": {"mean_phone_margin_range": [-5, -4]}}}
    ]}


class ReceiptTests(unittest.TestCase):
    def test_missing_alignment_not_counted_as_failure_or_success(self):
        report = compare([receipt()])["reports"][0]
        self.assertEqual(report["references"], 2)
        self.assertEqual(report["comparable_pairs"], 1)
        self.assertEqual(report["expected_beats_wrong"], 1)
        self.assertEqual(report["warm_median_of_reference_medians_ms"], 100)
        self.assertIsNone(report["references_detail"]["nie"]["separation"])

    def test_audio_identity_and_sequence_evidence(self):
        first = receipt()
        second = receipt()
        for item in (first, second):
            for i, sample in enumerate(item["samples"]):
                sample["source_audio_sha256"] = str(i) * 64
            first_sample = item["samples"][0]["unreviewed_target_probes"]
            first_sample["tak"]["best_sequence_log_probability_per_frame"] = -.2
            first_sample["nie"]["best_sequence_log_probability_per_frame"] = -.8
        result = compare([first, second])
        self.assertTrue(result["source_audio_identity_verified"])
        self.assertEqual(result["reports"][0]["sequence_expected_beats_wrong"], 1)
        second["samples"][0]["source_audio_sha256"] = "a" * 64
        with self.assertRaises(ValueError):
            compare([first, second])
        self.assertFalse(compare([receipt()])["source_audio_identity_verified"])

    def test_reject_different_reference_cohorts(self):
        other = receipt()
        other["samples"].pop()
        with self.assertRaises(ValueError):
            compare([receipt(), other])

    def test_reject_different_wrong_target(self):
        other = receipt()
        p = other["samples"][0]["unreviewed_target_probes"]
        p["proszę"] = p.pop("nie")
        with self.assertRaises(ValueError):
            compare([receipt(), other])

    def test_invalid_or_unwitnessed_receipt_rejected(self):
        for change in ("grade", "duplicate", "timing", "margin"):
            bad = copy.deepcopy(receipt())
            if change == "grade":
                bad["learner_grade"] = 88
            elif change == "duplicate":
                bad["samples"].append(bad["samples"][0])
            elif change == "timing":
                bad["samples"][0]["model_inference_ms"] = [10]
            else:
                bad["samples"][0]["unreviewed_target_probes"]["tak"]["mean_phone_margin_range"] = [2, 1]
            with self.assertRaises(ValueError):
                compare([bad])


if __name__ == "__main__":
    unittest.main()
