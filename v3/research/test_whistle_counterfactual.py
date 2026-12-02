import math
import unittest
from whistle_counterfactual import selection,summarize

class CounterfactualTests(unittest.TestCase):
    def fixtures(self):
        entries={}
        support={}
        for i,p in enumerate(("s̪","ʂ")):
            for j in range(5):
                w=f"word{i}{j}"
                entries[w]={("a",p,"k")}
                support[w]={"speaker"+str(i*10+j),"speaker"+str(i*10+j+1)}
        return entries,support

    def test_selects_both_directions_with_unique_words_and_one_changed_phone(self):
        entries,support=self.fixtures()
        entries["ambiguous"]={("a","s̪","k"),("a","ʂ","k")}
        entries["repeated"]={("s̪","a","s̪")}
        support["ambiguous"]=support["repeated"]={"one","two"}
        groups=selection(entries,support,{"a","k","s̪","ʂ"},(("s̪","ʂ"),))
        self.assertEqual(len(groups),1)
        a,b,left,right=groups[0]
        self.assertEqual((len(left),len(right)),(5,5))
        self.assertEqual(len({r[0] for r in left+right}),10)
        for word,first,second,index in left+right:
            self.assertEqual(sum(x!=y for x,y in zip(first,second)),1)
            self.assertNotEqual(first[index],second[index])
            self.assertIn(first,entries[word])
        self.assertEqual(selection(entries,support,{"a","k","s̪"},(("s̪","ʂ"),)),[])

    def test_reports_preference_not_learner_accuracy_and_abstains_without_support(self):
        entries,support=self.fixtures()
        groups=selection(entries,support,{"a","k","s̪","ʂ"},(("s̪","ʂ"),))
        vocab={"a":1,"k":2,"s̪":3,"ʂ":4}
        rows=[]
        for w,variants in entries.items():
            seq=next(iter(variants))
            matrix=[]
            for phone in seq:
                row=[0.01]*5
                row[vocab[phone]]=0.96
                matrix.append([math.log(x) for x in row])
            rows.extend([(w,matrix)]*2)
        report=summarize(groups,rows,vocab,lambda r:r[1],support)
        self.assertEqual(report["supported_groups"],1)
        self.assertEqual(report["groups"][0]["balanced_canonical_preference"],1)
        self.assertTrue(report["alternative_is_not_recorded"])
        self.assertIsNone(report["learner_grade"])
        self.assertIsNone(summarize(groups,rows[:-2],vocab,lambda r:r[1],support)["groups"][0]["balanced_canonical_preference"])
        self.assertEqual(summarize(groups,rows,vocab,lambda r:r[1],{w:{"one","two"} for w in support})["supported_groups"],0)
