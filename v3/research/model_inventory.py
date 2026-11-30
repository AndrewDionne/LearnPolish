"""Public model/dictionary preflight; exact token matching, no pronunciation grades."""
import argparse
import json
from pathlib import Path
from dictionary_coverage import dictionary, audit

# Contrast inventory only: alternatives are not interchangeable or automatically mapped.
POLISH_CORE = ("s", "ʂ", "ɕ", "z", "ʐ", "ʑ", "ɨ", "i", "ɲ", "ɛ", "ɔ", "w", "r")
POLISH_AFFRICATES = ("tɕ", "tʂ", "dʑ", "dʐ", "t̪s̪", "d̪z̪")


def compare(manifest, entries, vocab):
    if not isinstance(vocab, dict) or any(type(v) is not int or v < 0 for v in vocab.values()):
        raise ValueError("Expected token-to-id model vocabulary")
    report = audit(manifest, entries)
    inventory = {p for variants in entries.values() for variant in variants for p in variant}
    exact = inventory & vocab.keys()
    usable = 0
    for item in report["items_detail"]:
        if item["status"] == "dictionary_covered_unreviewed" and all(
            any(all(p in vocab for p in variant) for variant in word["alternatives"])
            for word in item["words"]
        ):
            usable += 1
    return {"status": "RESEARCH_ONLY", "dictionary_items": report["dictionary_covered"],
            "source_items": report["items"], "exact_token_candidate_items": usable,
            "dictionary_phone_inventory_count": len(inventory),
            "exact_dictionary_phone_count": len(exact),
            "unmapped_dictionary_phones": sorted(inventory - exact),
            "missing_core_contrasts": sorted(set(POLISH_CORE) - vocab.keys()),
            "missing_exact_affricates": sorted(set(POLISH_AFFRICATES) - vocab.keys()),
            "native_reviewed": 0, "learner_grade": None}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--manifest", required=True, type=Path)
    p.add_argument("--dictionary", required=True, type=Path)
    p.add_argument("--vocab", required=True, type=Path)
    args = p.parse_args()
    print(json.dumps(compare(json.loads(args.manifest.read_text()),
                             dictionary(args.dictionary.read_text(encoding="utf-8-sig"), upstream_mfa=True),
                             json.loads(args.vocab.read_text())), ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
