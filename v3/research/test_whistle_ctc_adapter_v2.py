import csv
import io
from pathlib import Path
import tempfile
import tarfile
import unittest

from whistle_ctc_adapter import role
from whistle_ctc_adapter_v2 import partition, CAPS


class AdapterV2PartitionTests(unittest.TestCase):
    def test_reserved_excludes_every_prior_word_and_speaker(self):
        words=["word"+chr(97+i)+chr(97+j) for i in range(4) for j in range(26)]
        dev=[w for w in words if role(w,"ptp-adapter-word-v1:")=="development"]
        held=[w for w in words if role(w,"ptp-adapter-word-v1:")=="held_out"]
        self.assertTrue(dev and len(held)>1)
        previous={"development":dev[:4],"held_out":held[:4]}
        speakers=["speaker"+str(i) for i in range(160)]
        dev_sp=[s for s in speakers if role(s,"ptp-adapter-speaker-v1:")=="development"]
        held_sp=[s for s in speakers if role(s,"ptp-adapter-speaker-v1:")=="held_out"]
        previous_speakers={"development":set(dev_sp[:10]),"held_out":set(held_sp[:10])}
        entries={w:{("a","b")} for w in words}
        with tempfile.TemporaryDirectory() as tmp:
            archive=Path(tmp)/"splits.tar.gz"
            table=io.StringIO()
            writer=csv.writer(table)
            writer.writerow(["path","word","valid","speaker","gender"])
            for i,s in enumerate(speakers):
                for w in words:
                    writer.writerow([f"{w}/{i}.opus",w,"true",s,"NA"])
            raw=table.getvalue().encode()
            with tarfile.open(archive,"w:gz") as tar:
                member=tarfile.TarInfo("test.csv")
                member.size=len(raw)
                tar.addfile(member,io.BytesIO(raw))
            lookup,selected,_=partition(archive,entries,set(words),previous,previous_speakers)
            self.assertTrue(all(selected[s] for s in CAPS))
            self.assertEqual(set(selected["validation"]),set(previous["held_out"]))
            self.assertFalse(set(selected["reserved"])&set(sum(previous.values(),[])))
            actual={s:set() for s in CAPS}
            for w,s,speaker in lookup.values():
                actual[s].add(speaker)
                self.assertIn(w,selected[s])
            self.assertFalse(actual["reserved"]&set().union(*previous_speakers.values()))
            self.assertFalse(actual["reserved"]&actual["validation"])
            self.assertFalse(actual["development"]&actual["validation"])
            self.assertFalse(actual["development"]&actual["reserved"])
            self.assertEqual(partition(archive,entries,set(words),previous,previous_speakers)[1],selected)
