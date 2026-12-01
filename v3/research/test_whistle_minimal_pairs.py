import unittest
from whistle_minimal_pairs import select_pairs, compare, summarize


class MinimalPairTests(unittest.TestCase):
    def test_only_exact_single_phone_contrast_and_disjoint_words(self):
        entries={"kasa":{("k","a","s̪","a")},"kasza":{("k","a","ʂ","a")},
                 "duplicate":{("k","a","ʂ","a")},"ambiguous":{("k","a","s̪","a"),("k","a","ʂ","a")},
                 "different":{("k","a","ʂ","ɛ")},"short":{("k","a","ʂ")}}
        speakers={w:{"one","two","three"} for w in entries}
        pairs=select_pairs(entries,speakers,{"duplicate","different"},
                           {"k","a","s̪","ʂ","ɛ"})
        self.assertEqual(pairs,[("kasa","kasza",("s̪","ʂ"))])
        self.assertEqual(select_pairs(entries,speakers,{"kasa","duplicate","different"},
                                      {"k","a","s̪","ʂ","ɛ"}),[])

    def test_direction_and_abstention(self):
        import math
        m=[[math.log(x) for x in row] for row in [[0.1,0.8,0.1],[0.8,0.1,0.1]]]
        self.assertEqual(compare(m,[1],[2])["outcome"],"correct")
        self.assertEqual(compare(m,[2],[1])["outcome"],"wrong")
        self.assertEqual(compare(m,[1],[1])["outcome"],"tie")
        self.assertIsNone(compare(m,[1,1,1],[2]))

    def test_balanced_accuracy_counts_abstentions_and_insufficient_support(self):
        import math
        a=[[math.log(x) for x in row] for row in [[0.1,0.8,0.1],[0.8,0.1,0.1]]]
        b=[[math.log(x) for x in row] for row in [[0.1,0.1,0.8],[0.8,0.1,0.1]]]
        rows=[("a",a)]*3+[("b",b)]*2+[("b",[])]
        pairs=[("a","b",("s̪","ʂ"))]
        ids=lambda w: [1] if w=="a" else [2]
        report=summarize(pairs,rows,ids,lambda r:r[1])
        self.assertEqual(report["adequately_supported_pairs"],1)
        self.assertAlmostEqual(report["balanced_accuracy_including_abstentions"],5/6)
        self.assertEqual(report["pairs"][0]["sides"][1]["abstained"],1)
        insufficient=summarize(pairs,rows[:-1],ids,lambda r:r[1])
        self.assertIsNone(insufficient["balanced_accuracy_including_abstentions"])
