"""Synthetic threshold-selection tests, not human or acoustic evidence."""
import copy
import unittest
from calibration import evaluate


def observations():
    result = []
    for split, speaker, word, values in (
        ("development", "fixture-a", "tak", [(2, "correct"), (3, "correct"), (-2, "error"), (-1, "error")]),
        ("held_out", "fixture-b", "nie", [(0, "correct"), (3, "correct"), (2, "error"), (-1, "error")])
    ):
        for i, (margin, label) in enumerate(values):
            result.append({"observation_id": f"{split}-{i}", "speaker_id": speaker,
                           "lexical_target": word, "split": split,
                           "margin": margin, "human_label": label,
                           "review_status": "blind_adjudicated",
                           "model_revision": "synthetic-model-v1", "phone_group": "synthetic",
                           "provenance": "licensed_public"})
    return result


class CalibrationTests(unittest.TestCase):
    def test_held_out_is_not_used_to_choose_threshold(self):
        rows = observations()
        result = evaluate(rows, minimum_per_label=2)
        self.assertEqual(result["threshold"], 2)
        self.assertEqual(result["development"]["false_correction_rate"], 0)
        self.assertEqual(result["development"]["error_detection_rate"], 1)
        self.assertEqual(result["held_out"]["false_correction_rate"], .5)
        self.assertEqual(result["held_out"]["error_detection_rate"], .5)
        self.assertIsNone(result["learner_grade"])
        rows[-1]["margin"] = 100
        self.assertEqual(evaluate(rows, minimum_per_label=2)["threshold"], 2)

    def test_inconclusive_does_not_become_error(self):
        rows = observations()
        extra = copy.deepcopy(rows[0])
        extra.update(observation_id="inconclusive", margin=None)
        rows.append(extra)
        result = evaluate(rows, minimum_per_label=2)
        self.assertEqual(result["development"]["inconclusive"], 1)
        self.assertEqual(result["development"]["coverage"], .8)
        self.assertIsNone(evaluate(rows)["threshold"])

    def test_reject_mixed_strata_and_review_or_split_leakage(self):
        for key, value in [("model_revision", "other"), ("phone_group", "other"),
                           ("speaker_id", "fixture-a"), ("lexical_target", "tak proszę"),
                           ("review_status", "unreviewed"), ("margin", float("inf"))]:
            rows = observations()
            rows[-1][key] = value
            with self.assertRaises(ValueError):
                evaluate(rows, minimum_per_label=2)


if __name__ == "__main__":
    unittest.main()
