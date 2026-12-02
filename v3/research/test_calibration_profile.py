import copy
import unittest

from calibration_profile import evaluate, fit_isotonic, predict, metrics


def fixtures():
    # Synthetic, separate speakers and lexical targets, never learner evidence.
    rows=[]
    for split in ("development","held_out"):
        for i in range(10):
            for label,margin in (("correct",2.0),("error",-2.0)):
                for repetition in range(2):
                    rows.append({
                        "observation_id":f"{split}-{i}-{label}-{repetition}",
                        "speaker_id":f"{split}-speaker-{i}",
                        "lexical_target":split.replace("_","") + chr(97+i),
                        "split":split,"human_label":label,"margin":margin,
                        "review_status":"blind_adjudicated","provenance":"licensed_public",
                        "model_revision":"synthetic","tokenizer_sha256":"a"*64,
                        "target_sha256":"b"*64,"frontend_id":"fixture","phone_group":"sibilant",
                        "sampling_protocol":"case_control"
                    })
    return rows


class CalibrationProfileTests(unittest.TestCase):
    def test_monotonic_fit_and_no_extrapolation(self):
        rows=[{"margin":m,"human_label":label} for m,label in
              [(-2,"error"),(-1,"correct"),(0,"error"),(1,"correct")]
              for _ in range(12)]
        bins=fit_isotonic(rows)
        self.assertEqual([b["probability"] for b in bins],[0,.5,1])
        self.assertIsNone(predict(bins,-3))
        self.assertIsNone(predict(bins,2))
        self.assertIsNone(predict(bins,None))
        self.assertEqual(predict(bins,-.5),.5)
        self.assertEqual(sum(b["n"] for b in bins),48)

    def test_sparse_bins_merge_and_remain_monotonic(self):
        rows=[{"margin":0,"human_label":"error"}]*20 + [
            {"margin":1,"human_label":"correct"}]+[
            {"margin":2,"human_label":"correct"}]*20
        bins=fit_isotonic(rows)
        self.assertTrue(all(b["n"]>=12 for b in bins))
        self.assertEqual(sum(b["n"] for b in bins),41)
        self.assertEqual(predict(bins,1),1)

    def test_held_out_does_not_change_fit_and_never_enables_production(self):
        rows=fixtures()
        report=evaluate(rows)
        self.assertEqual(report["held_out"]["coverage"],1)
        self.assertEqual(report["held_out"]["error_focus_rate_all_errors"],1)
        self.assertIsNotNone(report["held_out_speaker_bootstrap"])
        self.assertFalse(report["production_enabled"])
        self.assertIsNone(report["learner_grade"])
        changed=copy.deepcopy(rows)
        for r in changed:
            if r["split"]=="held_out":
                r["human_label"]="error" if r["human_label"]=="correct" else "correct"
        opposite=evaluate(changed)
        self.assertEqual(report["bins"],opposite["bins"])
        self.assertEqual(opposite["held_out"]["false_focus_rate_all_correct"],1)

    def test_missing_evidence_counts_in_denominator_and_never_zero_grade(self):
        rows=fixtures()
        for r in rows:
            if r["split"]=="held_out" and r["speaker_id"].endswith("-0"):
                r["margin"]=None
        report=evaluate(rows)
        self.assertIsNone(report["held_out"]) # minimum covered label count fails
        bins=fit_isotonic([r for r in rows if r["split"]=="development"])
        m=metrics([r for r in rows if r["split"]=="held_out"],bins)
        self.assertAlmostEqual(m["coverage"],.9)
        self.assertEqual(m["correct_missing"],2)
        self.assertEqual(m["error_missing"],2)

    def test_reject_leakage_duplicate_or_mismatched_provenance(self):
        for key,value in (("speaker_id","development-speaker-0"),
                          ("lexical_target","developmenta"),("tokenizer_sha256","c"*64),
                          ("model_revision","wrong"),("review_status","automatic"),
                          ("margin",float("nan")),("provenance","unconsented")):
            rows=fixtures()
            next(r for r in rows if r["split"]=="held_out")[key]=value
            with self.assertRaises(ValueError):
                evaluate(rows)
        rows=fixtures()
        rows.append(rows[0])
        with self.assertRaises(ValueError):
            evaluate(rows)


if __name__=="__main__":
    unittest.main()
