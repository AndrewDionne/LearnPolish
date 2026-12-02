"""Synthetic contrast tests: target mutation is not acoustic validation."""
import math
import unittest
from contrast_evidence import contrast_evidence


class ContrastTests(unittest.TestCase):
    def test_distinguishes_exact_single_token_targets(self):
        vocab = {"<pad>": 0, "s": 1, "ʂ": 2, "ɕ": 3}
        row = [math.log(p) for p in (.05,.75,.15,.05)]
        result = contrast_evidence([row], [[1]], vocab, 0)
        self.assertEqual(len(result), 2)
        self.assertEqual({r["alternative_token"] for r in result}, {"ʂ","ɕ"})
        self.assertTrue(all(r["expected_minus_alternative_per_frame"] > 0 for r in result))

    def test_no_accepted_variant_is_marked_wrong(self):
        vocab = {"<pad>": 0, "s": 1, "ʂ": 2}
        row = [math.log(p) for p in (.1,.7,.2)]
        self.assertEqual(contrast_evidence([row], [[1],[2]], vocab, 0), [])

    def test_missing_or_colliding_tokens_abstain(self):
        row = [math.log(p) for p in (.1,.7,.2)]
        self.assertEqual(contrast_evidence([row], [[1]], {"s": 1, "ʃ": 2}, 0), [])
        self.assertEqual(contrast_evidence([row], [[1]], {"s": 1, "ʂ": 1}, 0), [])

    def test_wrong_sound_can_outscore_expected(self):
        vocab = {"<pad>": 0, "s": 1, "ʂ": 2}
        row = [math.log(p) for p in (.05,.15,.8)]
        result = contrast_evidence([row], [[1]], vocab, 0)
        self.assertEqual(len(result), 1)
        self.assertLess(result[0]["expected_minus_alternative_per_frame"], 0)


if __name__ == "__main__":
    unittest.main()
