import math
import unittest

from posterior_reference import speech_vectors, distance, compare


def logrows(*rows):
    return [[math.log(v) for v in row] for row in rows]


class PosteriorReferenceTests(unittest.TestCase):
    def test_same_class_coordinate_system_and_tempo(self):
        first = logrows([.05,.9,.05],[.05,.05,.9])
        stretched = logrows([.05,.9,.05],[.05,.9,.05],[.05,.05,.9])
        reversed_ = list(reversed(first))
        self.assertAlmostEqual(distance(speech_vectors(first),speech_vectors(first)),0)
        result = compare(stretched,{"a":first,"b":reversed_},"a")
        self.assertTrue(result["strict_top1"])
        self.assertGreater(result["expected_distance"],0)

    def test_blank_frames_do_not_create_similarity(self):
        silence = logrows([.99,.005,.005])
        speech = logrows([.05,.9,.05])
        self.assertEqual(speech_vectors(silence),[])
        self.assertEqual(speech_vectors(silence+speech+silence),speech_vectors(speech))
        self.assertIsNone(compare(silence,{"a":speech,"b":speech},"a")["strict_top1"])

    def test_ties_and_invalid_evidence(self):
        same=logrows([.05,.9,.05])
        self.assertFalse(compare(same,{"a":same,"b":same},"a")["strict_top1"])
        for bad in ([[0,0,0]],[[float("nan"),-2,-2]],same+[[0,0]]):
            with self.assertRaises(ValueError):
                speech_vectors(bad)
        with self.assertRaises(ValueError):
            compare(same,{"a":same},"unknown")


if __name__=="__main__":
    unittest.main()
