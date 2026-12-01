"""Counterfactual single-phone preference on independent public recordings.

The alternative is a hypothetical sequence, not a recorded pronunciation
error. Canonical labels come from a single-variant dictionary. Both
directions of each contrast need independent lexical and speaker support;
no learner correctness or acoustic calibration is inferred.
"""
from collections import defaultdict
import csv
import io
from pathlib import PurePosixPath
import tarfile

from dictionary_coverage import normalize
from whistle_cross_recording import clip_key,digest,MAX_SPLIT_BYTES
from whistle_minimal_pairs import PRIORITY_CONTRASTS,compare

WORDS_PER_SIDE=5
MIN_WORDS=3
MIN_SPEAKERS=5

def selection(entries,support,allowed,contrasts=PRIORITY_CONTRASTS):
    result=[]
    # Assign a word at most once, avoiding duplicated evidence across groups.
    used=set()
    candidates={}
    for a,b in contrasts:
        for expected,alternative in ((a,b),(b,a)):
            words=[]
            for word,speakers in support.items():
                variants=entries.get(word,())
                if len(variants)!=1 or len(speakers)<2: continue
                phones=tuple(next(iter(variants)))
                if not 2<=len(phones)<=12 or not set(phones)<=allowed: continue
                if alternative not in allowed or phones.count(expected)!=1: continue
                index=phones.index(expected)
                substituted=phones[:index]+(alternative,)+phones[index+1:]
                words.append((word,phones,substituted,index))
            words.sort(key=lambda x:(digest("ptp-counterfactual-v1:"+expected+":"+alternative+":"+x[0]),x[0]))
            candidates[(expected,alternative)]=words
    # Allocate complete bidirectional groups, prioritizing rare groups
    # based only on metadata, before examining any acoustic evidence.
    groups=sorted(contrasts,key=lambda p:(min(len(candidates[p]),len(candidates[p[::-1]])),p))
    for a,b in groups:
        left=[row for row in candidates[(a,b)] if row[0] not in used]
        right=[row for row in candidates[(b,a)] if row[0] not in used]
        if len(left)<MIN_WORDS or len(right)<MIN_WORDS: continue
        left=left[:WORDS_PER_SIDE]
        left_words={row[0] for row in left}
        right=[row for row in right if row[0] not in left_words][:WORDS_PER_SIDE]
        if len(right)<MIN_WORDS: continue
        result.append((a,b,left,right))
        used.update(row[0] for row in left+right)
    return result

def metadata(archive,entries,excluded_words,excluded_speakers,allowed,available):
    if not 0<archive.stat().st_size<=MAX_SPLIT_BYTES:
        raise ValueError("Invalid metadata archive")
    records={}
    support=defaultdict(set)
    found=False
    with tarfile.open(archive,"r:gz") as tar:
        for member in tar:
            if not member.isfile() or PurePosixPath(member.name).name!="dev.csv": continue
            if found or member.size>MAX_SPLIT_BYTES: raise ValueError("Unexpected metadata")
            found=True
            reader=csv.reader(io.TextIOWrapper(tar.extractfile(member),encoding="utf-8-sig"))
            next(reader,None)
            for row in reader:
                if len(row)!=5: raise ValueError("Unexpected metadata schema")
                path,word,valid,speaker,_=row
                word=normalize(word.strip())
                if (word in excluded_words or word not in entries or
                    valid.strip().lower() not in ("true","1") or
                    not speaker or speaker.upper()=="NA" or speaker in excluded_speakers): continue
                key=clip_key(path)
                if key not in available: continue
                if key in records or len(records)>=500_000: raise ValueError("Duplicate/excess metadata")
                records[key]=(word,"contrast",speaker)
                support[word].add(speaker)
    if not found: raise ValueError("Missing dev metadata")
    selected=selection(entries,support,allowed)
    wanted={row[0] for _,_,left,right in selected for row in left+right}
    inventory=[{"phones":[a,b],"eligible_left_words":sum(
        len(entries[w])==1 and len(sp)>=2 and set(next(iter(entries[w])))<=allowed and
        2<=len(next(iter(entries[w])))<=12 and next(iter(entries[w])).count(a)==1 and b in allowed
        for w,sp in support.items()),
        "eligible_right_words":sum(
        len(entries[w])==1 and len(sp)>=2 and set(next(iter(entries[w])))<=allowed and
        2<=len(next(iter(entries[w])))<=12 and next(iter(entries[w])).count(b)==1 and a in allowed
        for w,sp in support.items())} for a,b in PRIORITY_CONTRASTS]
    return {k:v for k,v in records.items() if v[0] in wanted},selected,inventory

def summarize(groups,rows,vocab,predict,speakers_by_word):
    # Rows are actual independently sampled words. Do not output speaker IDs.
    matrices=[(r[0],predict(r)) for r in rows]
    report=[]
    for a,b,left,right in groups:
        directions=[]
        for expected,alternative,examples in ((a,b,left),(b,a,right)):
            words=[]
            observed_speakers=set()
            for word,canonical,substituted,index in examples:
                selected=[m for w,m in matrices if w==word]
                counts={"correct":0,"wrong":0,"tie":0,"abstained":0}
                for matrix in selected:
                    evidence=compare(matrix,[vocab[p] for p in canonical],
                        [vocab[p] for p in substituted]) if set(canonical+substituted)<=set(vocab) else None
                    counts[evidence["outcome"] if evidence else "abstained"]+=1
                if selected:
                    observed_speakers.update(speakers_by_word.get(word,set()))
                words.append({"word":word,"position":index,"recordings":len(selected),**counts,
                    "canonical_preference":counts["correct"]/len(selected) if selected else None})
            supported=[w for w in words if w["recordings"]>=2]
            # Do not silently drop unsupported selected words from an aggregate.
            adequate=(len(supported)==len(words) and len(words)>=MIN_WORDS
                      and len(observed_speakers)>=MIN_SPEAKERS)
            directions.append({"expected":expected,"alternative":alternative,
                "words":words,"speakers_sampled":len(observed_speakers),
                "adequate_support":adequate,"word_balanced_preference":
                sum(w["canonical_preference"] for w in words)/len(words) if adequate else None})
        adequate=all(d["adequate_support"] for d in directions)
        report.append({"phones":[a,b],"directions":directions,"adequate_support":adequate,
            "balanced_canonical_preference":sum(d["word_balanced_preference"] for d in directions)/2 if adequate else None})
    return {"selected_groups":len(report),"supported_groups":sum(g["adequate_support"] for g in report),
            "groups":report,"alternative_is_not_recorded":True,
            "human_error_labels":False,"learner_grade":None}
