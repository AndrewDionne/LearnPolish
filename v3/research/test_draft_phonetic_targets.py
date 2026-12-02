import unittest
from draft_phonetic_targets import target, generate, word_mapping, EXACT_DRAFTS
from dictionary_coverage import dictionary


def item(text,parts,key="fixture"):
    return {"id":key,"polish":text,"english":"fixture","audio":"generated/audio/fixture.mp3",
            "pronunciationSegments":{"segments":parts}}


class DraftTargetTests(unittest.TestCase):
    def test_dictionary_exact_segment_ownership(self):
        entries=dictionary("tak\tt̪ a k\ndzień\tdʑ ɛ ɲ\ndobry\td̪ ɔ b r ɨ")
        draft,reason=target(item("Dzień dobry",["Dzień"," ","do","bry"]),entries)
        self.assertIsNone(reason)
        self.assertEqual(draft["review_status"],"draft")
        self.assertEqual(draft["variants"][0]["phones"],[
            {"token":"dʑ","segments":[0]},{"token":"ɛ","segments":[0]},{"token":"ɲ","segments":[0]},
            {"token":"d̪","segments":[2]},{"token":"ɔ","segments":[2]},
            {"token":"b","segments":[3]},{"token":"r","segments":[3]},{"token":"ɨ","segments":[3]}])
        self.assertEqual(draft["variants"][0]["stressed_segments"],[])
        self.assertEqual(word_mapping("tak",[0,0,1],("t̪","a","k")),((0,),(0,),(1,)))

    def test_split_digraph_and_ambiguous_ownership(self):
        self.assertEqual(word_mapping("sz",[0,1],("ʂ",)),((0,1),))
        # ni can consume both letters or n+i separately. Do not select one
        # of those ownership patterns merely to create coloured feedback.
        self.assertIsNone(word_mapping("ni",[0,1],("ɲ","i")))
        self.assertEqual(word_mapping("ni",[0,0],("ɲ","i")),((0,),(0,)))

    def test_explicit_draft_rules_cover_exact_observed_sequences_only(self):
        for (word, phones), chunks in EXACT_DRAFTS.items():
            # Exercise each rule with each letter its own authored segment,
            # including collapsed clusters and shared phones.
            owners=list(range(len(word)))
            mapped=word_mapping(word,owners,phones)
            self.assertIsNotNone(mapped,word)
            self.assertEqual(len(mapped),len(phones),word)
            self.assertEqual({i for group in mapped for i in group},set(owners),word)
            self.assertIsNone(word_mapping(word,owners,phones+("unmapped_fixture",)),word)
            entries={word:{phones}}
            draft,reason=target(item(word,list(word)),entries)
            self.assertIsNone(reason,word)
            self.assertEqual(draft["review_status"],"draft")
            self.assertEqual([p["token"] for p in draft["variants"][0]["phones"]],list(phones))
        self.assertEqual(word_mapping("anna",[0,0,1,1],("a","n̪","a")),((0,),(0,1),(1,)))
        self.assertEqual(word_mapping("dziewięć",[0,0,0,0,1,1,1,1],
            ("dʑ","ɛ","vʲ","ɛ","ɲ","tɕ")),((0,),(0,),(1,),(1,),(1,),(1,)))
        # Do not silently drop a vowel or accept a questionable sequence to
        # achieve a coverage target; this remains a human-review gap.
        self.assertIsNone(word_mapping("dobrze",[0,0,0,1,1,1],("d̪","ɔ","p","ʂ")))

    def test_preserve_all_dictionary_variants_or_abstain(self):
        entries=dictionary("tak\tt̪ a k\ntak\tt̪ a ɡ")
        draft,reason=target(item("Tak",["Ta","k"]),entries)
        self.assertIsNone(reason)
        self.assertEqual(len(draft["variants"]),2)
        entries["tak"].add(("x","x","x"))
        self.assertEqual(target(item("Tak",["Ta","k"]),entries),(None,"unresolved_segment_mapping"))

    def test_document_draft_only_and_source_drift(self):
        entries=dictionary("tak\tt̪ a k")
        missing=item("Tak",["Ta","g"],"wrong")
        excluded=item("Tak",["Tak"],"excluded")
        excluded["referenceReview"]="practice_only"
        manifest={"schemaVersion":1,"lessons":[{"items":[item("Tak",["Tak"]),missing,excluded]}]}
        document,report=generate(manifest,entries)
        self.assertEqual(len(document["targets"]),1)
        self.assertEqual(report["native_reviewed"],0)
        self.assertEqual(report["counts"],{"draft":1,"missing_authored_segments":1,"not_recorded_reference":1})
        self.assertIsNone(report["learner_grade"])
