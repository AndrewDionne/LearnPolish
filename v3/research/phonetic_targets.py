"""Validate manually reviewed phonetic targets against exact original lesson items.

Offsets are not guessed: segment indices refer to original authored segment strings.
A phone may belong to multiple adjacent source segments. This is research only.
"""
import argparse
import hashlib
import json
from pathlib import Path
import unicodedata


def validate(manifest, targets):
    if manifest.get("schemaVersion") != 1 or targets.get("schema_version") != 1:
        raise ValueError("Unexpected source or target schema")
    if targets.get("status") != "research_only":
        raise ValueError("Research status required")
    source = {}
    for lesson in manifest["lessons"]:
        for item in lesson["items"]:
            if item["id"] in source:
                raise ValueError("Duplicate source ID")
            source[item["id"]] = item
    seen = set()
    reviewed = 0
    for target in targets["targets"]:
        key = target["source_id"]
        if key in seen or key not in source:
            raise ValueError("Duplicate or unknown target")
        seen.add(key)
        item = source[key]
        parts = target["segments"]
        if (target["polish"] != item["polish"] or not parts or
                any(not isinstance(p, str) or not p for p in parts) or
                "".join(parts) != item["polish"]):
            raise ValueError("Target source drift")
        if parts != (item.get("pronunciationSegments") or {}).get("segments"):
            raise ValueError("Not original source segment boundaries")
        review = target["review_status"]
        if review not in ("draft", "native_reviewed"):
            raise ValueError("Unknown review status")
        if review == "native_reviewed":
            if not isinstance(target.get("review_receipt"), str) or not target["review_receipt"].strip():
                raise ValueError("Reviewed target needs a nonpersonal review receipt")
            reviewed += 1
        variants = target["variants"]
        if not variants or len(variants) > 16:
            raise ValueError("Expected 1–16 explicit variants")
        unique = set()
        required = {i for i, p in enumerate(parts) if any(c.isalnum() for c in p)}
        for variant in variants:
            phones = variant["phones"]
            if not 0 < len(phones) <= 80:
                raise ValueError("Expected 1–80 phones")
            covered = set()
            previous = -1
            fingerprint = []
            for phone in phones:
                token, indices = phone["token"], phone["segments"]
                if (not isinstance(token, str) or not token or token != unicodedata.normalize("NFC", token)
                        or any(c.isspace() for c in token)):
                    raise ValueError("Expected NFC nonempty phone token")
                if (not indices or any(type(i) is not int for i in indices) or
                        indices != list(range(indices[0], indices[-1] + 1)) or
                        indices[0] < previous or not set(indices) <= required):
                    raise ValueError("Invalid or out-of-order phone mapping")
                covered.update(indices)
                previous = indices[0]
                fingerprint.append((token, tuple(indices)))
            if covered != required:
                raise ValueError("Every lexical segment needs explicit phone coverage")
            stress = variant.get("stressed_segments", [])
            if (any(type(i) is not int for i in stress) or
                    len(stress) != len(set(stress)) or not set(stress) <= required):
                raise ValueError("Invalid stress mapping")
            fingerprint = (tuple(fingerprint), tuple(stress))
            if fingerprint in unique:
                raise ValueError("Duplicate pronunciation variant")
            unique.add(fingerprint)
    return {"targets": len(seen), "native_reviewed": reviewed, "source_items": len(source),
            "status": "RESEARCH_ONLY", "learner_grade": None}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--manifest", required=True, type=Path)
    p.add_argument("--targets", required=True, type=Path)
    args = p.parse_args()
    source, targets = args.manifest.read_bytes(), args.targets.read_bytes()
    report = validate(json.loads(source), json.loads(targets))
    report["manifest_sha256"] = hashlib.sha256(source).hexdigest()
    report["targets_sha256"] = hashlib.sha256(targets).hexdigest()
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
