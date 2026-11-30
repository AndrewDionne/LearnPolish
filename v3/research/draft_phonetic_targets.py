"""Draft dictionary-to-original-segment ownership for human review.

McAuliffe & Sonderegger, Polish MFA dictionary v2.0.0 (CC BY 4.0).
The dictionary supplies ALL candidate phone sequences. Explicit orthographic
rules only propose which authored source segments own each phone. They do
not invent variants, change the text or claim realized phonetic accuracy.
A genuinely ambiguous mapping abstains, and nothing is native_reviewed.
"""
import argparse
from collections import Counter
from functools import lru_cache
import hashlib
from itertools import product
import json
from pathlib import Path
import re
import unicodedata

from dictionary_coverage import dictionary
from phonetic_targets import validate

# The exact upstream MFA token inventory is retained (e.g. dental t̪).
# Alternations below are permitted only when the dictionary actually contains
# that sequence; context-specific phonological review is still mandatory.
RAW_RULES = {
    "a":"a", "e":"ɛ", "o":"ɔ", "u":"u", "ó":"u", "y":"ɨ",
    "i":"i|j", "j":"j|j̃", "ł":"w", "l":"l|ʎ",
    "ą":"ɔ̃|ɔ|ɔ m|ɔ n̪|ɔ ŋ|ɔ j̃|ɔ w",
    "ę":"ɛ̃|ɛ|ɛ m|ɛ n̪|ɛ ŋ|ɛ j̃|ɛ w",
    "b":"b|p|bʲ|pʲ", "p":"p|b|pʲ|bʲ",
    "f":"f|v|fʲ|vʲ", "w":"v|f|vʲ|fʲ",
    "m":"m|mʲ", "n":"n̪|ɲ|ŋ|j̃", "ń":"ɲ|j̃",
    "d":"d̪|t̪|tʲ", "t":"t̪|d̪|tʲ",
    "g":"ɡ|k|ɟ|c", "k":"k|ɡ|c|ɟ",
    "h":"x|ç", "ch":"x|ç",
    "r":"r|rʲ", "s":"s̪|z̪", "z":"z̪|s̪",
    "ś":"ɕ|ʑ", "ź":"ʑ|ɕ", "ż":"ʐ|ʂ",
    "sz":"ʂ|ʐ", "rz":"ʐ|ʂ", "cz":"tʂ|dʐ",
    "c":"t̪s̪|d̪z̪", "dz":"d̪z̪|t̪s̪",
    "ć":"tɕ|dʑ", "dź":"dʑ|tɕ", "dż":"dʐ|tʂ",
    "si":"ɕ|ʑ|ɕ i|ʑ i", "zi":"ʑ|ɕ|ʑ i|ɕ i",
    "ci":"tɕ|dʑ|tɕ i|dʑ i", "dzi":"dʑ|tɕ|dʑ i|tɕ i",
    "ni":"ɲ|j̃|ɲ i", "ki":"c|c i|c j|k j", "gi":"ɟ|ɟ i|ɟ j|ɡ j",
    "bi":"bʲ|pʲ|bʲ i|pʲ i|bʲ j", "pi":"pʲ|bʲ|pʲ i|bʲ i|pʲ j",
    "mi":"mʲ|mʲ i|mʲ j", "fi":"fʲ|vʲ|fʲ i|vʲ i|fʲ j",
    "wi":"vʲ|fʲ|vʲ i|fʲ i|vʲ j", "li":"ʎ|l i|ʎ i", "ri":"rʲ|rʲ i",
    "x":"k s̪|ɡ z̪", "q":"k", "v":"v|f"
}
RULES={g:tuple(tuple(v.split()) for v in raw.split("|")) for g,raw in RAW_RULES.items()}
LEXICAL=re.compile(r"[^\W\d_]+",re.UNICODE)


def word_mapping(word, owners, phones, *, rules=RULES):
    """Return one unique owner pattern for exact dictionary phones, or None.

    Distinct grapheme parses with identical segment ownership are equivalent.
    If parses disagree about ownership, do not choose a favourable one.
    """
    if not word or len(word)>80 or len(phones)>80 or len(owners)!=len(word):
        return None
    if len(set(owners))==1:
        return tuple((owners[0],) for _ in phones)
    @lru_cache(maxsize=None)
    def visit(i,j):
        if i==len(word) and j==len(phones): return ((),)
        if i>=len(word) or j>=len(phones): return ()
        results=set()
        for width in (3,2,1):
            end=i+width
            if end>len(word): continue
            group=tuple(sorted(set(owners[i:end])))
            if group!=tuple(range(group[0],group[-1]+1)): continue
            for seq in rules.get(word[i:end],()):
                if phones[j:j+len(seq)]!=seq: continue
                for tail in visit(end,j+len(seq)):
                    results.add((group,)*len(seq)+tail)
                    if len(results)>1: return tuple(sorted(results))
        return tuple(results)
    patterns=visit(0,0)
    return patterns[0] if len(patterns)==1 else None


def target(item,entries, *, rules=RULES, diagnostics=None):
    text=item["polish"]
    parts=(item.get("pronunciationSegments") or {}).get("segments")
    if item.get("referenceReview")=="practice_only" or not item.get("audio"):
        return None,"not_recorded_reference"
    if not parts or len(parts)>32 or any(not p for p in parts) or "".join(parts)!=text:
        return None,"missing_authored_segments"
    if (text!=unicodedata.normalize("NFC",text)
            or any(c.isnumeric() or unicodedata.category(c).startswith("S") for c in text)):
        return None,"unsupported_source"
    lowered=text.lower()
    if len(lowered)!=len(text): return None,"unsupported_source"
    char_owners=[i for i,part in enumerate(parts) for _ in part]
    required={i for i,part in enumerate(parts) if any(c.isalnum() for c in part)}
    alternatives=[]
    count=1
    for match in LEXICAL.finditer(lowered):
        word=match.group()
        pronunciations=sorted(entries.get(word,()))
        if not pronunciations:
            if diagnostics is not None: diagnostics.append({"word":word,"reason":"missing_dictionary_word"})
            return None,"missing_dictionary_word"
        count*=len(pronunciations)
        if count>16: return None,"too_many_variants"
        candidates=[]
        for phones in pronunciations:
            if not phones or any(p!=unicodedata.normalize("NFC",p) for p in phones):
                return None,"invalid_dictionary_token"
            pattern=word_mapping(word,char_owners[match.start():match.end()],phones,rules=rules)
            if pattern is None:
                if diagnostics is not None: diagnostics.append({"word":word,"phones":list(phones),"segments":char_owners[match.start():match.end()],"reason":"unresolved_segment_mapping"})
                return None,"unresolved_segment_mapping"
            candidates.append([{"token":p,"segments":list(indices)} for p,indices in zip(phones,pattern)])
        alternatives.append(candidates)
    if not alternatives: return None,"unsupported_source"
    variants=[]
    for combination in product(*alternatives):
        phones=[phone for word in combination for phone in word]
        if len(phones)>80 or {i for p in phones for i in p["segments"]}!=required:
            return None,"unresolved_segment_mapping"
        variants.append({"phones":phones,"stressed_segments":[]})
    return {"source_id":item["id"],"polish":text,"segments":parts,
            "review_status":"draft","variants":variants},None


def generate(manifest,entries):
    targets=[]
    counts=Counter()
    unresolved=[]
    for lesson in manifest["lessons"]:
        for item in lesson["items"]:
            details=[]
            draft,reason=target(item,entries,diagnostics=details)
            if draft:
                targets.append(draft)
                counts["draft"]+=1
            else:
                counts[reason]+=1
                unresolved.append({"source_id":item["id"],"reason":reason,"details":details})
    document={"schema_version":1,"status":"research_only","targets":targets}
    verified=validate(manifest,document)
    return document,{"status":"DRAFT_TARGET_MAPPING_RESEARCH_ONLY",
        "counts":dict(sorted(counts.items())),"source_items":verified["source_items"],
        "native_reviewed":0,"learner_grade":None,"unresolved":unresolved,
        "dictionary_variants_retained":sum(len(t["variants"]) for t in targets)}


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--manifest",type=Path,required=True)
    p.add_argument("--dictionary",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    args=p.parse_args()
    source=args.manifest.read_bytes()
    raw=args.dictionary.read_bytes()
    document,report=generate(json.loads(source),dictionary(raw.decode("utf-8-sig"),upstream_mfa=True))
    with args.output.open("x",encoding="utf-8") as f:
        json.dump(document,f,ensure_ascii=False,indent=2)
    report.update(manifest_sha256=hashlib.sha256(source).hexdigest(),
                  dictionary_sha256=hashlib.sha256(raw).hexdigest(),
                  target_sha256=hashlib.sha256(args.output.read_bytes()).hexdigest())
    # Public aggregate only; exact target file remains on ephemeral runner.
    unresolved=report.pop("unresolved")
    # These are original PUBLIC curriculum words and dictionary tokens, not
    # learner speech. Compact deduplicated diagnostics for editorial review.
    unique={json.dumps(d,ensure_ascii=False,sort_keys=True):d for row in unresolved for d in row["details"]}
    print(json.dumps({"status":"PUBLIC_DRAFT_MAPPING_DIAGNOSTICS","details":[unique[k] for k in sorted(unique)]},ensure_ascii=False))
    print(json.dumps(report,ensure_ascii=False,allow_nan=False))
