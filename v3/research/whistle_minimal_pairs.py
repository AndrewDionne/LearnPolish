"""Real Polish minimal-pair research from the existing licensed MSWC shard.

Only canonical, single-variant dictionary words differing by ONE phone
substitution in a predefined contrast are eligible. Select from metadata,
before inference, excluding all words and speakers previously sampled.
Actual lexical labels are not human-adjudicated learner error labels.
"""
from collections import defaultdict
import csv
import io
from pathlib import PurePosixPath
import tarfile

from dictionary_coverage import normalize
from whistle_cross_recording import clip_key, digest, MAX_SPLIT_BYTES
from ctc_sequence import sequence_log_probability

CONTRASTS = (
    ("s̪", "ʂ"), ("s̪", "ɕ"), ("ʂ", "ɕ"),
    ("z̪", "ʐ"), ("z̪", "ʑ"), ("ʐ", "ʑ"),
    ("t̪s̪", "tʂ"), ("t̪s̪", "tɕ"), ("tʂ", "tɕ"),
    ("d̪z̪", "dʐ"), ("d̪z̪", "dʑ"), ("dʐ", "dʑ"),
    ("ɨ", "i"), ("l", "w"), ("r", "l"),
    ("p", "b"), ("t̪", "d̪"), ("k", "ɡ"), ("f", "v"),
    ("m", "n̪"), ("n̪", "ɲ"), ("ɛ", "a")
)
CAP = 6
MIN_PER_SIDE = 3
MAX_PAIRS = 24


def select_pairs(entries, speaker_support, excluded_words, allowed_phones):
    # Index by unchanged phone context and substitution position. This
    # avoids a quadratic dictionary scan and excludes homophones/insertions.
    index = defaultdict(lambda: defaultdict(list))
    for word, speakers in speaker_support.items():
        variants = entries.get(word, ())
        if word in excluded_words or len(speakers) < MIN_PER_SIDE or len(variants) != 1:
            continue
        phones = tuple(next(iter(variants)))
        if not 2 <= len(phones) <= 12 or not set(phones) <= allowed_phones:
            continue
        for pos, phone in enumerate(phones):
            index[(phones[:pos], phones[pos+1:])][phone].append(word)
    candidates = defaultdict(list)
    for context, by_phone in index.items():
        for a,b in CONTRASTS:
            for left in by_phone.get(a, ()):
                for right in by_phone.get(b, ()):
                    candidates[(a,b)].append((left,right))
    # Round-robin across contrast groups, fixed hash within each group.
    # A word participates in at most one pair. No prediction or confidence
    # information is used to choose favorable examples.
    for key, pairs in candidates.items():
        pairs.sort(key=lambda pair: (digest("ptp-minimal-pair-v1:"+"/".join(pair)),pair))
    result=[]
    used=set()
    while len(result)<MAX_PAIRS:
        added=False
        for key in CONTRASTS:
            pairs=candidates[key]
            while pairs:
                a,b=pairs.pop(0)
                if a in used or b in used: continue
                result.append((a,b,key))
                used.update((a,b))
                added=True
                break
            if len(result)>=MAX_PAIRS: break
        if not added: break
    return result


def metadata(archive, entries, excluded_words, excluded_speakers, allowed_phones):
    if not 0<archive.stat().st_size<=MAX_SPLIT_BYTES:
        raise ValueError("Invalid metadata archive")
    records={}
    speakers=defaultdict(set)
    found=False
    with tarfile.open(archive,"r:gz") as tar:
        for member in tar:
            if not member.isfile() or PurePosixPath(member.name).name!="test.csv": continue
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
                    not speaker or speaker.upper()=="NA" or speaker in excluded_speakers):
                    continue
                variants=entries[word]
                if len(variants)!=1: continue
                phones=next(iter(variants))
                if not 2<=len(phones)<=12 or not set(phones)<=allowed_phones: continue
                key=clip_key(path)
                if key in records or len(records)>=500_000: raise ValueError("Duplicate/excess metadata")
                records[key]=(word,"contrast",speaker)
                speakers[word].add(speaker)
    if not found: raise ValueError("Missing test metadata")
    pairs=select_pairs(entries,speakers,excluded_words,allowed_phones)
    wanted={w for a,b,_ in pairs for w in (a,b)}
    return {k:v for k,v in records.items() if v[0] in wanted},pairs


def compare(matrix, expected, alternative):
    first=sequence_log_probability(matrix,expected,0)
    second=sequence_log_probability(matrix,alternative,0)
    # An impossible path is not evidence of a true error; abstain if
    # either sequence is unsupported by the duration/model.
    if first is None or second is None: return None
    margin=(first-second)/len(matrix)
    return {"outcome":"correct" if margin>1e-9 else "wrong" if margin< -1e-9 else "tie",
            "margin_per_frame":margin}


def summarize(pairs, rows, ids, predict):
    result=[]
    for a,b,contrast in pairs:
        sides=[]
        for expected,alternative in ((a,b),(b,a)):
            selected=[r for r in rows if r[0]==expected]
            outcomes={"correct":0,"wrong":0,"tie":0,"abstained":0}
            for row in selected:
                first,second=ids(expected),ids(alternative)
                evidence=compare(predict(row),first,second) if first and second else None
                outcomes[evidence["outcome"] if evidence else "abstained"]+=1
            sides.append({"word":expected,"recordings":len(selected),**outcomes})
        adequate=all(s["recordings"]>=MIN_PER_SIDE for s in sides)
        rate=sum(s["correct"]/s["recordings"] for s in sides)/2 if adequate else None
        result.append({"phones":list(contrast),"sides":sides,"adequate_support":adequate,
                       "balanced_strict_accuracy":rate})
    adequate=[p for p in result if p["adequate_support"]]
    return {"selected_pairs":len(result),"adequately_supported_pairs":len(adequate),
            "balanced_accuracy_including_abstentions":sum(p["balanced_strict_accuracy"] for p in adequate)/len(adequate) if adequate else None,
            "pairs":result}
