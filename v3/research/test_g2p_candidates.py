import unittest
from g2p_candidates import candidates_from_paths, evaluate, missing_words, CONTROLS


def item(key,word):
    return {"id":key,"polish":word,"english":"fixture","audio":"generated/audio/fixture.mp3",
            "pronunciationSegments":{"segments":[word]}}


class G2PCandidatesTests(unittest.TestCase):
    def test_exact_inventory_deduplicates_cost_and_rejects_bad_tokens(self):
        actual=candidates_from_paths([("a|b",3),("a b",1),("b",2),
            ("a unknown",0),("a",float("nan")),("",0)],{"a","b"})
        self.assertEqual(actual,[{"phones":["a","b"],"path_cost":1},{"phones":["b"],"path_cost":2}])

    def test_candidate_overlay_does_not_replace_dictionary_or_claim_review(self):
        entries={w:{("a",)} for w in CONTROLS}
        manifest={"schemaVersion":1,"lessons":[{"items":[item("known","tak"),item("new","testword")]}]}
        def decode(w):
            return [{"phones":["a"],"path_cost":1}]
        report,document=evaluate(manifest,entries,decode)
        self.assertEqual(missing_words(manifest,entries),["testword"])
        self.assertNotIn("testword",entries)
        self.assertEqual(report["dictionary_drafts_unchanged"],1)
        self.assertEqual(report["new_reviewable_items"],1)
        self.assertEqual(document["targets"][0]["source_id"],"new")
        self.assertEqual(document["targets"][0]["review_status"],"draft")
        self.assertIsNone(report["learner_grade"])
        failed,output=evaluate(manifest,entries,lambda _: [{"phones":["b"],"path_cost":1}])
        self.assertEqual(failed["status"],"G2P_COMPATIBILITY_CONTROL_FAILED")
        self.assertIsNone(output)
