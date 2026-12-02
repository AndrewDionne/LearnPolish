"""Fit monotonic phone-level research calibration on independently reviewed data.

A posterior margin is not a probability of correct learner articulation.
Even a successful held-out result is research evidence only. Case-control
samples cannot establish population-calibrated probabilities without a
representative sampling protocol. No model or policy is enabled by this file.
"""
import argparse
from collections import defaultdict
import json
import math
from pathlib import Path
from statistics import mean
import random

from dictionary_coverage import words

MAX_ROWS = 100_000
MIN_BIN = 12
MIN_SPEAKERS = 10
MIN_WORDS = 10
MIN_OBSERVATIONS = 20
# Proposed research policy, not a production threshold or owner decision.
CLOSE_THRESHOLD = 0.85
FOCUS_THRESHOLD = 0.35


def fit_isotonic(rows):
    """Pool adjacent violators, retaining support and abstention bounds."""
    groups = defaultdict(list)
    for row in rows:
        if row["margin"] is not None:
            groups[row["margin"]].append(int(row["human_label"] == "correct"))
    blocks = []
    for margin, labels in sorted(groups.items()):
        blocks.append({"low":margin,"high":margin,"n":len(labels),"correct":sum(labels)})
        while len(blocks)>1:
            a,b=blocks[-2:]
            if a["correct"]*b["n"] <= b["correct"]*a["n"]:
                break
            blocks[-2:] = [{"low":a["low"],"high":b["high"],
                            "n":a["n"]+b["n"],"correct":a["correct"]+b["correct"]}]
    # Merge adjacent under-supported bins with a nearest fitted probability.
    # A weighted average preserves monotonicity between their neighbours.
    while len(blocks)>1:
        i=next((i for i,b in enumerate(blocks) if b["n"]<MIN_BIN),None)
        if i is None:
            break
        b=blocks[i]
        choices=[j for j in (i-1,i+1) if 0<=j<len(blocks)]
        j=min(choices,key=lambda j:(abs(b["correct"]/b["n"]-
                                      blocks[j]["correct"]/blocks[j]["n"]),j))
        low,high=sorted((i,j))
        a,b=blocks[low:high+1]
        blocks[low:high+1]=[{"low":a["low"],"high":b["high"],
                            "n":a["n"]+b["n"],"correct":a["correct"]+b["correct"]}]
    return [{**b,"probability":b["correct"]/b["n"]} for b in blocks]


def predict(bins, margin):
    if margin is None or not bins or margin<bins[0]["low"] or margin>bins[-1]["high"]:
        return None
    for i,b in enumerate(bins):
        # Midpoints define deterministic cut boundaries across gaps.
        edge=(b["high"]+bins[i+1]["low"])/2 if i+1<len(bins) else b["high"]
        if margin<=edge:
            return b["probability"] if b["n"]>=MIN_BIN else None
    return None


def metrics(rows,bins):
    counts={"correct_close":0,"correct_focus":0,"correct_review":0,"correct_missing":0,
            "error_close":0,"error_focus":0,"error_review":0,"error_missing":0}
    brier=[]
    for row in rows:
        p=predict(bins,row["margin"])
        label=row["human_label"]
        if p is None:
            decision="missing"
        else:
            decision="close" if p>=CLOSE_THRESHOLD else "focus" if p<=FOCUS_THRESHOLD else "review"
            brier.append((p-int(label=="correct"))**2)
        counts[label+"_"+decision]+=1
    correct=sum(v for k,v in counts.items() if k.startswith("correct_"))
    errors=sum(v for k,v in counts.items() if k.startswith("error_"))
    return {**counts,"coverage":len(brier)/len(rows) if rows else None,
        "false_focus_rate_all_correct":counts["correct_focus"]/correct if correct else None,
        "missed_error_rate_all_errors":counts["error_close"]/errors if errors else None,
        "error_focus_rate_all_errors":counts["error_focus"]/errors if errors else None,
        "brier_on_covered":mean(brier) if brier else None}


def speaker_bootstrap(rows,bins):
    """Resample speakers, not individual phones from correlated utterances."""
    groups=defaultdict(list)
    for row in rows:
        groups[row["speaker_id"]].append(row)
    speakers=sorted(groups)
    if len(speakers)<MIN_SPEAKERS:
        return None
    rng=random.Random(4107)
    keys=("coverage","false_focus_rate_all_correct","error_focus_rate_all_errors")
    values={k:[] for k in keys}
    # Aggregate each speaker once. Preserve the original within-speaker
    # correlations and avoid rerunning per-phone prediction in every draw.
    speaker_counts={s:metrics(groups[s],bins) for s in speakers}
    for _ in range(1000):
        chosen=rng.choices(speakers,k=len(speakers))
        c={k:sum(speaker_counts[s][k] for s in chosen) for k in (
            "correct_close","correct_focus","correct_review","correct_missing",
            "error_close","error_focus","error_review","error_missing")}
        n_correct=sum(v for k,v in c.items() if k.startswith("correct_"))
        n_error=sum(v for k,v in c.items() if k.startswith("error_"))
        if not n_correct or not n_error:
            continue
        values["coverage"].append(1-(c["correct_missing"]+c["error_missing"])/(n_correct+n_error))
        values["false_focus_rate_all_correct"].append(c["correct_focus"]/n_correct)
        values["error_focus_rate_all_errors"].append(c["error_focus"]/n_error)
    def interval(a):
        if len(a)<950:
            return None
        a=sorted(a)
        return [a[int(0.025*(len(a)-1))],a[int(0.975*(len(a)-1))]]
    return {k:interval(v) for k,v in values.items()}


def evaluate(rows):
    if not isinstance(rows,list) or not 0<len(rows)<=MAX_ROWS:
        raise ValueError("Expected bounded nonempty observation list")
    seen=set()
    split_rows=defaultdict(list)
    speaker_splits=defaultdict(set)
    word_splits=defaultdict(set)
    signature=None
    for row in rows:
        # A learned adapter has its own output inventory; never masquerade
        # its digest as the unrecovered original encoder tokenizer.
        identities=[key for key in ("tokenizer_sha256","adapter_sha256") if key in row]
        if len(identities)!=1:
            raise ValueError("Exactly one original tokenizer or learned adapter identity required")
        identity_key=identities[0]
        current=(row["model_revision"],row[identity_key],row["frontend_id"],
                 row["target_sha256"],row["phone_group"],row["sampling_protocol"],identity_key)
        if any(not isinstance(v,str) or not v.strip() for v in current):
            raise ValueError("Missing exact calibration provenance")
        for digest in (current[1],current[3]):
            if len(digest)!=64 or any(c not in "0123456789abcdef" for c in digest):
                raise ValueError("Invalid provenance digest")
        if current[5] not in ("representative_learner_cohort","case_control"):
            raise ValueError("Explicit sampling protocol required")
        if signature is not None and signature!=current:
            raise ValueError("Do not pool model/target/phone/population strata")
        signature=current
        key=row["observation_id"]
        split=row["split"]
        speaker=row["speaker_id"]
        lexical=words(row["lexical_target"])
        if not isinstance(key,str) or not key.strip() or key in seen:
            raise ValueError("Duplicate or invalid observation identity")
        if split not in ("development","held_out") or not lexical or not isinstance(speaker,str) or not speaker.strip():
            raise ValueError("Missing split/speaker/lexical identity")
        if row["human_label"] not in ("correct","error") or row["review_status"]!="blind_adjudicated":
            raise ValueError("Independent human review required")
        if row["provenance"] not in ("licensed_public","explicitly_consented"):
            raise ValueError("Unauthorized recording provenance")
        margin=row["margin"]
        if margin is not None and (type(margin) not in (int,float) or not math.isfinite(margin) or abs(margin)>1000):
            raise ValueError("Invalid bounded margin")
        seen.add(key)
        speaker_splits[speaker].add(split)
        for word in lexical:
            word_splits[word].add(split)
        split_rows[split].append(row)
    if any(len(v)>1 for v in (*speaker_splits.values(),*word_splits.values())):
        raise ValueError("Speaker or lexical leakage across partitions")
    def support(part):
        return {"speakers":len({r["speaker_id"] for r in part}),
                "words":len({w for r in part for w in words(r["lexical_target"])}),
                **{label:sum(r["human_label"]==label and r["margin"] is not None for r in part)
                    for label in ("correct","error")}}
    dev,held=split_rows["development"],split_rows["held_out"]
    ds,hs=support(dev),support(held)
    report={"status":"ISOTONIC_RESEARCH_ONLY","learner_grade":None,"production_enabled":False,
        "model_revision":signature[0],signature[6]:signature[1],"frontend_id":signature[2],
        "target_sha256":signature[3],"phone_group":signature[4],"sampling_protocol":signature[5],
        "development_support":ds,"held_out_support":hs,"bins":[],"held_out":None,
        "held_out_speaker_bootstrap":None,"reason":"Insufficient independent support"}
    for part in (ds,hs):
        if part["speakers"]<MIN_SPEAKERS or part["words"]<MIN_WORDS or min(part["correct"],part["error"])<MIN_OBSERVATIONS:
            return report
    bins=fit_isotonic(dev)
    report.update(bins=bins,development=metrics(dev,bins),held_out=metrics(held,bins),
        held_out_speaker_bootstrap=speaker_bootstrap(held,bins),
        reason="Research-only fit; sampling protocol and independent release approval required")
    return report


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--observations",required=True,type=Path)
    args=p.parse_args()
    print(json.dumps(evaluate(json.loads(args.observations.read_text())),indent=2,allow_nan=False))
