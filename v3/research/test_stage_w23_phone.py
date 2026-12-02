import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile

from stage_w23_phone import stage,inspect,NAMES,FILES

class StageW23PhoneTests(unittest.TestCase):
    def test_only_allowlisted_files_are_transferred(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder=Path(tmp).resolve()/"candidate"; folder.mkdir()
            for name in FILES: (folder/name).write_text("{}")
            package=folder/"WhistleW23.mlpackage"; package.mkdir()
            file=package/"Manifest.json"; file.write_text("{}")
            (folder/"private-corpus.json").write_text("never copy")
            receipt={"adapter_sha256":"a"*64}
            output=Path(tmp)/"transfer.zip"
            with patch("stage_w23_phone.inspect",return_value=(receipt,[file])):
                report=stage(folder,output)
                with zipfile.ZipFile(output) as archive:
                    names=archive.namelist()
                self.assertEqual(len(names),4)
                self.assertFalse(any("corpus" in name for name in names))
                self.assertFalse(report["production_enabled"])
                with self.assertRaises(ValueError): stage(folder,output)

    def test_reject_incomplete_or_stale_preparation_before_package(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder=Path(tmp)
            (folder/"receipt.json").write_text("{}")
            with self.assertRaises(ValueError): inspect(folder)
            draft=b'{"adapter_sha256":"'+b"a"*64+b'","document":{"status":"research_only"}}'
            receipt={"status":"W23_LOCAL_PRODUCT_CANDIDATE_PREPARED",
                "production_enabled":False,"learner_grade":None,"adapter_sha256":"a"*64,
                "source_commit":"b"*40,"classes":46,"native_public_pcm_probes":13,
                "native_reviewed_targets":0,"draft_target_sha256":hashlib.sha256(draft).hexdigest()}
            (folder/"receipt.json").write_text(json.dumps(receipt))
            (folder/"w23-draft-targets.json").write_bytes(draft)
            fixtures={"schema":2,"adapter_sha256":"a"*64,"classes":46,"production_enabled":False,
                      "fixtures":[{"name":n} for n in NAMES]}
            (folder/"w23-public-fixtures.json").write_text(json.dumps(fixtures))
            native={"status":"NATIVE_W23_PUBLIC_PCM_PARITY_PASS","adapterSHA256":"a"*64,
                    "classes":46,"runtime":"macOS","compute":"cpu","rows":[{"name":n} for n in NAMES]}
            (folder/"native-w23-receipt.json").write_text(json.dumps(native))
            with self.assertRaisesRegex(ValueError,"Missing original package"): inspect(folder)
            (folder/"w23-draft-targets.json").write_text("stale")
            with self.assertRaisesRegex(ValueError,"Draft targets"): inspect(folder)
