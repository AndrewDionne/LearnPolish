"""Generate review-only candidates for missing public Polish curriculum words.

McAuliffe & Sonderegger, MontrealCorpusTools/polish_mfa, CC BY 4.0.
Exact HF revision 5026bb1ee238f0b4ebb2a61691ead7aedf4ec361, G2P v3.2.0
Phonetisaurus model. Uses a bounded input-symbol lattice and top-three
rewrites, following the published MFA v3.2.0 generator's symbol convention.
These are predicted canonical phones, NOT dictionary entries, human-reviewed
targets, acoustic measurements or pronunciation grades.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path
import unicodedata

from dictionary_coverage import dictionary, words
from draft_phonetic_targets import generate

REVISION="5026bb1ee238f0b4ebb2a61691ead7aedf4ec361"
MODEL_SHA="6cd154e2550106e71660ebb55442698ebd9203171c17fe28659a12ef6658d667"
CONTROLS=("tak","nie","dzień","dobry","proszę","dziękuję","jeden","dwa",
          "trzy","cztery","pięć","sześć","siedem","osiem","dziewięć","dziesięć")
TOP=3


def sha(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f,"sha256").hexdigest()


def missing_words(manifest, entries):
    result={w for lesson in manifest["lessons"] for item in lesson["items"]
            if item.get("audio") and item.get("referenceReview")!="practice_only"
            for w in words(item["polish"]) if w not in entries}
    if len(result)>256: raise ValueError("Unexpected missing vocabulary count")
    return sorted(result)


def candidates_from_paths(paths, inventory):
    result={}
    for raw,weight in paths:
        tokens=tuple(raw.replace("|"," ").split())
        if (not tokens or len(tokens)>80 or any(p not in inventory for p in tokens)
                or any(p!=unicodedata.normalize("NFC",p) for p in tokens)
                or not math.isfinite(weight)):
            continue
        result[tokens]=min(result.get(tokens,math.inf),weight)
    return [{"phones":list(p),"path_cost":w} for p,w in
            sorted(result.items(),key=lambda x:(x[1],x[0]))[:TOP]]


def load_rewriter(model_dir, inventory):
    import pynini
    import pywrapfst
    from pynini.lib import rewrite
    meta=json.loads((model_dir/"meta.json").read_text())
    if (meta["version"]!="3.2.0" or meta["architecture"]!="phonetisaurus"
            or meta["grapheme_order"]!=2 or meta["sequence_separator"]!="|"
            or meta["unicode_decomposition"] or set(meta["phones"])!=inventory):
        raise ValueError("G2P model metadata/phone inventory mismatch")
    path=model_dir/"model.fst"
    if not 0<path.stat().st_size<=50_000_000 or sha(path)!=MODEL_SHA:
        raise ValueError("G2P model digest mismatch")
    graphemes=pywrapfst.SymbolTable.read_text(str(model_dir/"graphemes.sym"))
    phones=pywrapfst.SymbolTable.read_text(str(model_dir/"phones.sym"))
    model=pynini.Fst.read(str(path))
    model.set_input_symbols(graphemes)
    model.set_output_symbols(phones)
    alphabet=set(meta["graphemes"])
    def decode(word):
        if not 0<len(word)<=80 or any(c not in alphabet for c in word):
            return []
        lattice=pynini.Fst()
        for _ in range(len(word)+1): lattice.add_state()
        one=pywrapfst.Weight.one(lattice.weight_type())
        for i in range(len(word)):
            for width in (1,2):
                if i+width>len(word): continue
                label=graphemes.find("|".join(word[i:i+width]))
                if label!=pywrapfst.NO_LABEL:
                    lattice.add_arc(i,pywrapfst.Arc(label,label,one,i+width))
        lattice.set_start(0)
        lattice.set_final(len(word),one)
        lattice.set_input_symbols(graphemes)
        lattice.set_output_symbols(graphemes)
        try:
            composed=rewrite.rewrite_lattice(lattice,model)
            top=rewrite.lattice_to_nshortest(composed,TOP)
            paths=top.paths(output_token_type=phones)
            results=[]
            while not paths.done():
                results.append((paths.ostring(),float(paths.weight())))
                paths.next()
            return candidates_from_paths(results,inventory)
        except rewrite.Error:
            return []
    return decode


def evaluate(manifest,entries,decode):
    # This is an implementation compatibility control, not a held-out test:
    # these words may have been used to train the upstream G2P model.
    controls=[w for w in CONTROLS if w in entries]
    known={w:decode(w) for w in controls}
    matched=sum(any(tuple(p["phones"]) in entries[w] for p in known[w]) for w in controls)
    base={"status":"G2P_DRAFT_RESEARCH_ONLY","model_revision":REVISION,
          "model_sha256":MODEL_SHA,"license":"CC-BY-4.0",
          "control_words":len(controls),"control_top3_dictionary_matches":matched,
          "control_is_not_independent":True,"learner_grade":None,"native_reviewed":0}
    if len(controls)<12 or matched*5<len(controls)*4:
        return {**base,"status":"G2P_COMPATIBILITY_CONTROL_FAILED"},None
    missing=missing_words(manifest,entries)
    proposals={w:decode(w) for w in missing}
    # Do not mutate the pinned dictionary. This temporary overlay is used
    # only to identify reviewable source-bound candidates.
    overlay=dict(entries)
    overlay.update({w:{tuple(p["phones"]) for p in variants}
                    for w,variants in proposals.items() if variants})
    original,_=generate(manifest,entries)
    augmented,_=generate(manifest,overlay)
    original_ids={t["source_id"] for t in original["targets"]}
    added=[t for t in augmented["targets"] if t["source_id"] not in original_ids]
    proposed_ids={t["source_id"] for t in added}
    document={"schema_version":1,"status":"research_only",
              "source":"g2p_candidate_overlay_not_dictionary","model_revision":REVISION,
              "predictions":proposals,"targets":added}
    return {**base,"missing_words":len(missing),"words_with_predictions":sum(bool(v) for v in proposals.values()),
            "new_reviewable_items":len(proposed_ids),"dictionary_drafts_unchanged":len(original_ids),
            "candidate_only_total":len(original_ids)+len(proposed_ids),
            "predictions":proposals},document


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("manifest","dictionary","model-dir","output"):
        p.add_argument("--"+name,type=Path,required=True)
    args=p.parse_args()
    entries=dictionary(args.dictionary.read_text(encoding="utf-8-sig"),upstream_mfa=True)
    inventory={p for variants in entries.values() for phones in variants for p in phones}
    report,document=evaluate(json.loads(args.manifest.read_text()),entries,
                             load_rewriter(args.model_dir,inventory))
    report.update(dictionary_sha256=sha(args.dictionary),manifest_sha256=sha(args.manifest))
    if document is not None:
        with args.output.open("x",encoding="utf-8") as f:
            json.dump(document,f,ensure_ascii=False,indent=2,allow_nan=False)
        report["candidate_file_sha256"]=sha(args.output)
    print(json.dumps(report,ensure_ascii=False,allow_nan=False))
