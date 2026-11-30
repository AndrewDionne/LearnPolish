"""Audit source-bound phonetic targets against an explicit local MFA-style dictionary.

Research only: dictionary alternatives are not native-reviewed display mappings.
No audio, remote access, learner grade or curriculum modification.
"""
import argparse
from collections import defaultdict
import hashlib
import json
from pathlib import Path
import re
import unicodedata


def normalize(word):
    return unicodedata.normalize("NFC", word).lower()


def words(text):
    return re.findall(r"[^\W\d_]+", normalize(text), flags=re.UNICODE)


def dictionary(text, *, upstream_mfa=False):
    entries = defaultdict(set)
    for number, line in enumerate(text.splitlines(), 1):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        columns = line.strip().split("\t")
        if len(columns) != 2:
            raise ValueError(f"Dictionary line {number}: expected word TAB phones (convert weighted format explicitly)")
        word, phones = columns
        tokens = tuple(phones.split())
        if not tokens:
            raise ValueError(f"Dictionary line {number}: empty phones")
        if words(word) != [normalize(word)]:
            # MFA dictionaries include nonlexical markers, numeric and compound
            # entries. They are outside this lexical audit, not guessed targets.
            if upstream_mfa and word.strip():
                continue
            raise ValueError(f"Dictionary line {number}: invalid word")
        entries[normalize(word)].add(tokens)
    if not entries:
        raise ValueError("Empty dictionary")
    return entries


def audit(manifest, entries):
    if manifest.get("schemaVersion") != 1 or not isinstance(manifest.get("lessons"), list):
        raise ValueError("Expected source lesson manifest v1")
    result = []
    seen = set()
    for lesson in manifest["lessons"]:
        for item in lesson["items"]:
            key, polish = item["id"], item["polish"]
            if not key or key in seen or not polish.strip() or not item["english"].strip():
                raise ValueError("Missing/duplicate source identity or translation")
            seen.add(key)
            # Punctuation is not a phone; digits/symbols require separate authored targets.
            lexical = words(polish)
            unsupported = any(c.isnumeric() or unicodedata.category(c).startswith("S") for c in polish)
            missing = sorted(set(w for w in lexical if w not in entries))
            covered = bool(lexical) and not missing and not unsupported
            result.append({"source_id": key, "polish": polish, "status":
                           "dictionary_covered_unreviewed" if covered else "unmapped",
                           "missing_words": missing, "unsupported_symbol": unsupported,
                           "words": [{"word": w, "alternatives": [list(p) for p in sorted(entries.get(w, ()))]}
                                     for w in lexical]})
    if not result:
        raise ValueError("Empty source inventory")
    return {"status": "RESEARCH_ONLY", "items": len(result),
            "dictionary_covered": sum(x["status"] == "dictionary_covered_unreviewed" for x in result),
            "native_reviewed": 0, "items_detail": result}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--manifest", required=True, type=Path)
    p.add_argument("--dictionary", required=True, type=Path)
    p.add_argument("--dictionary-id", required=True, help="Version/license provenance, not a local path")
    p.add_argument("--upstream-mfa", action="store_true", help="Exclude nonlexical entries from unweighted upstream MFA dictionaries")
    p.add_argument("--output", required=True, type=Path)
    args = p.parse_args()
    raw = args.dictionary.read_bytes()
    source = args.manifest.read_bytes()
    report = audit(json.loads(source), dictionary(raw.decode("utf-8-sig"), upstream_mfa=args.upstream_mfa))
    report["upstream_mfa"] = args.upstream_mfa
    report["dictionary_id"] = args.dictionary_id
    report["dictionary_sha256"] = hashlib.sha256(raw).hexdigest()
    report["manifest_sha256"] = hashlib.sha256(source).hexdigest()
    with args.output.open("x", encoding="utf-8") as f:
        json.dump(report, f, ensure_ascii=False, indent=2)
        f.write("\n")
    print(f"Coverage only: {report['dictionary_covered']}/{report['items']}; native reviewed 0")


if __name__ == "__main__":
    main()
