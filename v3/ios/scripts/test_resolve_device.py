import importlib.util
from pathlib import Path
import unittest

spec=importlib.util.spec_from_file_location("resolve_device",Path(__file__).with_name("resolve-device.py"))
module=importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
resolve=module.resolve
CORE="aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
HARDWARE="00000000-1111111111111111"
ROW={"identifier":CORE,"hardwareProperties":{"productType":"iPhone17,1","udid":HARDWARE}}

class DeviceResolutionTests(unittest.TestCase):
    def doc(self,*rows):
        return {"result":{"devices":list(rows)}}

    def test_explicit_aliases_resolve_same_device(self):
        for selected in (CORE.upper(),HARDWARE):
            self.assertEqual(resolve(self.doc(ROW),selected),(CORE,HARDWARE))

    def test_reject_ambiguous_partial_non_phone_missing_hardware(self):
        for data,selected in (
            (self.doc(ROW,ROW),CORE),
            (self.doc(ROW),"aaaaaaaa"),
            (self.doc({"identifier":CORE,"hardwareProperties":{"productType":"iPad17,1","udid":HARDWARE}}),CORE),
            (self.doc({"identifier":CORE,"hardwareProperties":{"productType":"iPhone17,1"}}),CORE),
            (self.doc(),CORE),
        ):
            with self.assertRaises(ValueError): resolve(data,selected)
