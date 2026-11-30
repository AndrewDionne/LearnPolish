import csv
import io
from pathlib import Path
import tarfile
import tempfile
import unittest

from whistle_cross_recording import metadata, cohort, classify, digest, CAPS


def tar(path, entries):
    with tarfile.open(path,"w:gz") as out:
        for name, data in entries:
            item=tarfile.TarInfo(name)
            item.size=len(data)
            out.addfile(item,io.BytesIO(data))


class CrossRecordingTests(unittest.TestCase):
    def test_deterministic_bounded_disjoint_speaker_cohort(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            rows=[["file","keyword","is_valid","speaker_id","gender"]]
            files=[]
            for i in range(80):
                speaker=f"synthetic-{i}"
                for word in ("tak","nie"):
                    key=f"{word}/clip-{i}.opus"
                    rows.append([key,word,"True",speaker,"NA"])
                    files.append((key.replace("/","_"),b"fixture"))
            rows.extend([["tak/bad.opus","tak","False","bad","NA"],
                         ["tak/unknown.opus","tak","True","NA","NA"]])
            stream=io.StringIO()
            csv.writer(stream).writerows(rows)
            tar(root/"split.tar.gz",[("test.csv",stream.getvalue().encode())])
            tar(root/"audio.tar.gz",files+[("tak_bad.opus",b"x"),("tak_unknown.opus",b"x")])
            lookup=metadata(root/"split.tar.gz")
            self.assertEqual(len(lookup),160)
            first,counts=cohort([root/"audio.tar.gz"],lookup)
            self.assertEqual(set(first),{(w,r) for w in ("tak","nie") for r in CAPS})
            for (word,role),pool in first.items():
                self.assertEqual(len(pool),CAPS[role])
            references=set().union(*(set(p) for (w,r),p in first.items() if r=="reference"))
            queries=set().union(*(set(p) for (w,r),p in first.items() if r=="query"))
            self.assertFalse(references & queries)
            self.assertEqual(counts,{"reference":len(references),"query":len(queries)})
            tar(root/"reverse.tar.gz",list(reversed(files)))
            second,_=cohort([root/"reverse.tar.gz"],lookup)
            self.assertEqual(first,second)

    def test_retrieval_requires_comparable_other_word_and_abstains(self):
        a=[(1.0,0.0),(0.0,1.0)]
        b=list(reversed(a))
        self.assertTrue(classify(a,{"tak":[a],"nie":[b]},"tak")["correct"])
        self.assertFalse(classify(a,{"tak":[a],"nie":[a]},"tak")["correct"])
        self.assertIsNone(classify([],{"tak":[a],"nie":[b]},"tak"))
        self.assertIsNone(classify(a,{"tak":[a]},"tak"))


if __name__=="__main__":
    unittest.main()
