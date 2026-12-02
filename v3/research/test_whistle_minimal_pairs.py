import unittest
from whistle_minimal_pairs import select_pairs, compare, summarize, metadata, available_audio_keys, PRIORITY_CONTRASTS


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

    def test_unused_split_selects_only_available_unseen_priority_pairs(self):
        import csv, io, tarfile, tempfile
        from pathlib import Path
        entries={"kasa":{("k","a","s̪","a")},"kasza":{("k","a","ʂ","a")},
                 "testword":{("k","a","ɕ","a")}}
        with tempfile.TemporaryDirectory() as tmp:
            folder=Path(tmp)
            split=folder/"splits.tar.gz"
            audio=folder/"audio.tar.gz"
            keys=set()
            with tarfile.open(split,"w:gz") as tar:
                for partition in ("test","dev"):
                    buf=io.StringIO()
                    writer=csv.writer(buf)
                    writer.writerow(["path","word","valid","speaker","gender"])
                    for word in entries:
                        for i in range(5):
                            key=f"{partition}-{word}-{i}"
                            writer.writerow([key+".opus",word,"true","speaker"+str(i),"NA"])
                            if partition=="dev" and word!="testword": keys.add(key)
                    raw=buf.getvalue().encode()
                    member=tarfile.TarInfo(partition+".csv")
                    member.size=len(raw)
                    tar.addfile(member,io.BytesIO(raw))
            with tarfile.open(audio,"w:gz") as tar:
                for key in sorted(keys):
                    raw=b"fixture"
                    member=tarfile.TarInfo(key+".opus")
                    member.size=len(raw)
                    tar.addfile(member,io.BytesIO(raw))
            available=available_audio_keys(audio)
            self.assertEqual(available,keys)
            lookup,pairs=metadata(split,entries,set(),{"speaker0"},
                {"k","a","s̪","ʂ","ɕ"},split_name="dev",
                contrasts=PRIORITY_CONTRASTS,available_keys=available)
            self.assertEqual(pairs,[("kasa","kasza",("s̪","ʂ"))])
            self.assertEqual(len(lookup),8)
            self.assertTrue(set(lookup)<=available)
            self.assertFalse(any(s=="speaker0" for _,_,s in lookup.values()))
            self.assertFalse(metadata(split,entries,{"kasa"},{"speaker0"},
                {"k","a","s̪","ʂ","ɕ"},split_name="dev",
                contrasts=PRIORITY_CONTRASTS,available_keys=available)[1])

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
