import csv
import io
from pathlib import Path
import tempfile
import tarfile
import unittest

from whistle_ctc_adapter import (select_metadata, role, greedy, minimum_frames,
                                  edit_distance, CAPS)


class CTCAdapterTests(unittest.TestCase):
    def test_ctc_repeat_requirements_and_sequence_distance(self):
        self.assertEqual(minimum_frames([1,1,2,2,1]),7)
        self.assertEqual(greedy([0,1,1,0,1,2,2,0]),[1,1,2])
        self.assertEqual(edit_distance([1,2],[1,1,2]),1)
        self.assertEqual(edit_distance([1,2,3],[2,4]),2)
        self.assertEqual(edit_distance([],[1,2]),2)

    def test_joint_split_is_fixed_and_excludes_ambiguous_dictionary_entries(self):
        words=["word"+chr(97+i) for i in range(24)]
        entries={w:{("x","y")} for w in words}
        entries["ambiguous"]={("x","y"),("x","z")}
        entries["tak"]={("x","z")}
        with tempfile.TemporaryDirectory() as tmp:
            archive=Path(tmp)/"split.tar.gz"
            table=io.StringIO()
            writer=csv.writer(table)
            writer.writerow(["file","keyword","valid","speaker","gender"])
            for i in range(100):
                for w in entries:
                    writer.writerow([f"{w}/{i}.opus",w,"true",f"speaker{i}","NA"])
            raw=table.getvalue().encode()
            with tarfile.open(archive,"w:gz") as tar:
                member=tarfile.TarInfo("test.csv")
                member.size=len(raw)
                tar.addfile(member,io.BytesIO(raw))
            lookup,selected,targets=select_metadata(archive,entries,set(words))
            self.assertNotIn("ambiguous",targets)
            self.assertIn("tak",selected["held_out"])
            self.assertFalse(set(selected["development"])&set(selected["held_out"]))
            speakers={s:set() for s in CAPS}
            for w,s,speaker in lookup.values():
                self.assertIn(w,selected[s])
                self.assertEqual(role(speaker,"ptp-adapter-speaker-v1:"),s)
                speakers[s].add(speaker)
            self.assertFalse(speakers["development"]&speakers["held_out"])
            self.assertTrue(all(speakers.values()))
            self.assertEqual(select_metadata(archive,entries,set(words)),(lookup,selected,targets))
