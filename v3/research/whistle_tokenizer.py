"""Recover CAT lexicon tokenizer state without executing serialized classes.

CAT's LexiconTokenizer builds IDs by iterating a Python set. Rebuilding from
the text lexicon would silently permute trained output classes. The original
serialized state must be recovered with a strictly limited pickle reader.
"""
import argparse
from collections import OrderedDict
import io
import json
import pickle
from pathlib import Path


class LexiconState:
    def __setstate__(self, state):
        if not isinstance(state, dict):
            raise ValueError("Invalid serialized lexicon state")
        self.state = state


class StateReader(pickle.Unpickler):
    def find_class(self, module, name):
        if (module, name) in (("collections", "OrderedDict"), ("typing", "OrderedDict")):
            return OrderedDict
        if (module, name) == ("cat.shared.tokenizer", "LexiconTokenizer"):
            return LexiconState
        raise pickle.UnpicklingError(f"Unsupported tokenizer global {module}.{name}")

    def persistent_load(self, pid):
        raise pickle.UnpicklingError("Persistent objects are not supported")


def recover(data, *, expected_classes=37):
    if expected_classes not in (37, 75):
        raise ValueError("Only explicitly supported published class inventories are accepted")
    if not 0 < len(data) <= 32_000_000:
        raise ValueError("Unexpected tokenizer size")
    stream = io.BytesIO(data)
    obj = StateReader(stream).load()
    if stream.read(1):
        raise ValueError("Unexpected trailing tokenizer bytes")
    if isinstance(obj, LexiconState):
        obj = obj.state
    if not isinstance(obj, dict):
        raise ValueError("Expected serialized lexicon state dictionary")
    # CAT save format may wrap state_dict and tokenizer class.
    if "state_dict" in obj and isinstance(obj["state_dict"], dict):
        obj = obj["state_dict"]
    units = obj.get("units", obj.get("_units"))
    mapping = obj.get("w2pid", obj.get("_w2pid"))
    bos = obj.get("bos", obj.get("_bos_token"))
    unk = obj.get("unk", obj.get("_unk_token"))
    if not isinstance(units, dict) or not isinstance(mapping, dict):
        raise ValueError("Missing serialized token IDs")
    if (len(units) != expected_classes or any(not isinstance(k, str) or type(v) is not int for k,v in units.items())
            or set(units.values()) != set(range(expected_classes)) or units.get(bos) != 0 or unk not in units or units.get(unk) == 0):
        diagnostic = {"unit_count": len(units), "bos": bos, "bos_id": units.get(bos),
                      "unknown": unk, "unknown_id": units.get(unk),
                      "id_range": [min(units.values()), max(units.values())]
                      if units and all(type(v) is int for v in units.values()) else None,
                      "unit_preview": sorted(units.items(), key=lambda kv: str(kv[1]))[:120]}
        raise ValueError("Unexpected class inventory or blank ID: " + json.dumps(diagnostic, ensure_ascii=False))
    checked = {}
    for word, ids in mapping.items():
        if (not isinstance(word, str) or not isinstance(ids, (list,tuple)) or not ids
                or any(type(i) is not int or i not in range(expected_classes) for i in ids)):
            raise ValueError("Invalid lexical entry")
        checked[word] = list(ids)
    return {"units": dict(units), "word_to_ids": checked, "blank": 0, "unknown": units[unk]}


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--tokenizer", type=Path, required=True)
    p.add_argument("--output", type=Path, required=True)
    args = p.parse_args()
    result = recover(args.tokenizer.read_bytes())
    args.output.write_text(json.dumps(result, ensure_ascii=False), encoding="utf-8")
    print(json.dumps({"status": "TOKEN_ID_RECOVERY_RESEARCH_ONLY", "units": result["units"],
                      "lexical_entries": len(result["word_to_ids"]), "blank": result["blank"],
                      "unknown": result["unknown"]}, ensure_ascii=False))
