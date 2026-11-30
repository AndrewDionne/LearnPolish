import itertools
import math
import unittest
from ctc_sequence import sequence_log_probability


class SequenceTests(unittest.TestCase):
    def test_forward_matches_exhaustive_paths(self):
        probabilities = [[.2,.6,.2],[.5,.2,.3],[.1,.3,.6]]
        rows = [[math.log(x) for x in row] for row in probabilities]
        for target in ([1], [1,2], [1,1], [2,2,2]):
            expected = 0.
            for path in itertools.product(range(3), repeat=3):
                collapsed = [v for i,v in enumerate(path) if (i == 0 or path[i-1] != v) and v != 0]
                if collapsed == target:
                    expected += math.prod(probabilities[i][v] for i,v in enumerate(path))
            result = sequence_log_probability(rows, target, 0)
            if expected:
                self.assertAlmostEqual(math.exp(result), expected, places=12)
            else:
                self.assertIsNone(result)

    def test_reject_invalid_or_empty_input(self):
        row = [math.log(.2), math.log(.6), math.log(.2)]
        for rows, target, blank in [([], [1], 0), ([row], [], 0), ([row], [0], 0),
                                     ([row], [3], 0), ([[0,0,0]], [1], 0),
                                     ([[float('nan'),0,0]], [1], 0), ([row], [1,1], 0)]:
            self.assertIsNone(sequence_log_probability(rows, target, blank))


if __name__ == "__main__":
    unittest.main()
