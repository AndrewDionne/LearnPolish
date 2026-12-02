"""Bounded Polish cross-recording retrieval using MSWC CC-BY-4.0.

Mazumder et al., Multilingual Spoken Words Corpus, NeurIPS 2021.
Public dataset revision 0bc9df68e92fd6bb54176bf7eb29e2b9e97cb218.
We do not identify speakers, output their identifiers, or redistribute clips.
The corpus uses forced-aligned lexical labels, NOT human phoneme error labels.
Overlap with model training or original lesson speakers is not established.
"""
import argparse
import csv
from collections import defaultdict
import hashlib
import io
import json
from pathlib import Path, PurePosixPath
import tarfile
import tempfile
import time
import subprocess
import wave

from reference_smoke import select, PROMPTS, CONTRAST_PROMPTS
from whistle_inference import load_encoder, REVISION, sha
from posterior_reference import speech_vectors, distance

DATASET_REVISION="0bc9df68e92fd6bb54176bf7eb29e2b9e97cb218"
WORDS=tuple(w for w in PROMPTS+CONTRAST_PROMPTS if " " not in w)
CAPS={"reference":3,"query":6}
MAX_CLIP_BYTES=256_000
MAX_ARCHIVE_BYTES=1_200_000_000
MAX_SPLIT_BYTES=50_000_000


def digest(text):
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def clip_key(path):
    # Matches official data loader: flatten the original relative path.
    return PurePosixPath("_".join(path.split("/"))).stem


def metadata(archive):
    if archive.stat().st_size>MAX_SPLIT_BYTES:
        raise ValueError("Split archive outside bounded size")
    found={}
    with tarfile.open(archive,"r:gz") as tar:
        for member in tar:
            if not member.isfile() or PurePosixPath(member.name).name!="test.csv":
                continue
            if found or member.size>MAX_SPLIT_BYTES:
                raise ValueError("Unexpected metadata size or duplicate split")
            f=tar.extractfile(member)
            reader=csv.reader(io.TextIOWrapper(f,encoding="utf-8-sig"))
            next(reader,None)
            for row in reader:
                if len(row)!=5:
                    raise ValueError("Unexpected MSWC metadata schema")
                path,word,valid,speaker,_gender=row
                word=word.casefold().strip()
                if word not in WORDS or valid.strip().lower() not in ("true","1") or not speaker or speaker.upper()=="NA":
                    continue
                key=clip_key(path)
                role="reference" if int(digest("ptp-mswc-role-v1:"+speaker),16)%2==0 else "query"
                if key in found:
                    raise ValueError("Duplicate lexical clip identity")
                found[key]=(word,role,speaker)
    if not found:
        raise ValueError("No valid target metadata found")
    return found


def cohort(archives,lookup,*,caps=CAPS):
    """Read only selected regular files, never extract archive paths.
    Deterministic smallest hashed clip rank for distinct speakers per word/role.
    """
    if not {role for _,role,_ in lookup.values()} <= set(caps) or any(
            type(n) is not int or not 1<=n<=6 for n in caps.values()):
        raise ValueError("Invalid bounded cohort roles or caps")
    pools=defaultdict(dict)
    if sum(path.stat().st_size for path in archives)>MAX_ARCHIVE_BYTES:
        raise ValueError("Audio archives exceed aggregate bounded size")
    for path in archives:
        if not 0<path.stat().st_size<=MAX_ARCHIVE_BYTES:
            raise ValueError("Audio archive exceeds bounded size")
        with tarfile.open(path,"r|gz") as tar:
            for member in tar:
                if not member.isfile() or not 0<member.size<=MAX_CLIP_BYTES:
                    continue
                suffix=PurePosixPath(member.name).suffix.lower()
                if suffix not in (".opus",".wav"):
                    continue
                key=PurePosixPath(member.name).stem
                if key not in lookup:
                    continue
                word,role,speaker=lookup[key]
                rank=digest("ptp-mswc-clip-v1:"+key)
                pool=pools[(word,role)]
                old=pool.get(speaker)
                if old is not None and old[0]<=rank:
                    continue
                if old is None and len(pool)>=caps[role]:
                    worst=max(pool,key=lambda s:pool[s][0])
                    if pool[worst][0]<=rank:
                        continue
                    del pool[worst]
                data=tar.extractfile(member).read(MAX_CLIP_BYTES+1)
                if len(data)!=member.size:
                    raise ValueError("Invalid selected audio member")
                pool[speaker]=(rank,suffix,data)
    speakers={role:set() for role in caps}
    for (_,role),pool in pools.items():
        speakers[role].update(pool)
    roles=list(speakers)
    if any(speakers[a] & speakers[b] for i,a in enumerate(roles) for b in roles[i+1:]):
        raise ValueError("Speaker leakage")
    return pools, {k:len(v) for k,v in speakers.items()}


def classify(query,banks,expected):
    scores={}
    for word,bank in banks.items():
        values=[d for reference in bank if (d:=distance(query,reference)) is not None]
        if values:
            scores[word]=min(values)
    if expected not in scores:
        return None
    alternatives={w:d for w,d in scores.items() if w!=expected}
    if not alternatives:
        return None
    wrong=min(alternatives,key=lambda w:(alternatives[w],w))
    return {"correct":scores[expected]<alternatives[wrong]-1e-9,
            "expected_distance":scores[expected],"nearest_wrong":wrong,
            "nearest_wrong_distance":alternatives[wrong]}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for key in ("model-dir","cat-source","manifest","splits"):
        p.add_argument("--"+key,type=Path,required=True)
    p.add_argument("--archive",type=Path,action="append",required=True)
    args=p.parse_args()
    if not 1<=len(args.archive)<=4:
        raise ValueError("Expected one to four bounded test shards")
    import torch
    import torchaudio
    import numpy as np
    import imageio_ffmpeg
    torch.set_num_threads(2)
    pools,speaker_counts=cohort(args.archive,metadata(args.splits))
    source=select(json.loads(args.manifest.read_text()),args.manifest.parent,WORDS)
    eligible=[w for w in WORDS if w in source and
              len(pools[(w,"reference")])>=2 and len(pools[(w,"query")])>=3]
    inventory={w:{role:len(pools[(w,role)]) for role in CAPS} for w in WORDS}
    if len(eligible)<4:
        print(json.dumps({"status":"INSUFFICIENT_CROSS_RECORDING_COHORT",
                          "dataset_revision":DATASET_REVISION,"inventory":inventory,
                          "learner_grade":None},ensure_ascii=False))
        return
    model=load_encoder(args.cat_source,json.loads((args.model_dir/"config.json").read_text()),
                       args.model_dir/"best-3.pt")
    def encode(path,wav):
        subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(),"-nostdin","-v","error","-y",
            "-i",str(path),"-ac","1","-ar","16000","-c:a","pcm_s16le",str(wav)],
            check=True,timeout=15,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        with wave.open(str(wav),"rb") as f:
            if not 400<=f.getnframes()<=160000:
                return []
            pcm=torch.from_numpy(np.frombuffer(f.readframes(f.getnframes()),dtype="<i2")
                                 .astype(np.float32)).unsqueeze(0)
        if not pcm.any():
            return []
        features=torchaudio.compliance.kaldi.fbank(pcm,num_mel_bins=80,
            sample_frequency=16000,dither=0.0,frame_length=25.0,frame_shift=10.0)
        with torch.inference_mode():
            logits,lens=model(features.unsqueeze(0),torch.tensor([len(features)],dtype=torch.long))
            matrix=torch.log_softmax(logits[0,:int(lens[0])],dim=-1).tolist()
        return speech_vectors(matrix)
    rows=[]
    lesson_bank={}
    corpus_bank={}
    with tempfile.TemporaryDirectory() as tmp:
        wav=Path(tmp)/"clip.wav"
        def encode_bytes(suffix,data):
            path=Path(tmp)/("source"+suffix)
            path.write_bytes(data)
            return encode(path,wav)
        for word in eligible:
            lesson_bank[word]=[encode(source[word],wav)]
            corpus_bank[word]=[encode_bytes(suffix,data)
                for _,suffix,data in pools[(word,"reference")].values()]
        for word in eligible:
            for _,suffix,data in pools[(word,"query")].values():
                begin=time.perf_counter()
                query=encode_bytes(suffix,data)
                prepared=time.perf_counter()
                one=classify(query,lesson_bank,word)
                many=classify(query,corpus_bank,word)
                rows.append({"word":word,"lesson_reference":one,"corpus_reference":many,
                    "decode_feature_inference_ms":round((prepared-begin)*1000,2),
                    "comparison_ms":round((time.perf_counter()-prepared)*1000,2)})
    def summary(key):
        known=[r[key] for r in rows if r[key] is not None]
        return {"queries":len(rows),"strict_top1":sum(x["correct"] for x in known),
                "abstained":len(rows)-len(known)}
    print(json.dumps({"status":"CROSS_RECORDING_RETRIEVAL_RESEARCH_ONLY",
        "dataset":"MLCommons/ml_spoken_words","dataset_revision":DATASET_REVISION,
        "license":"CC-BY-4.0","citation":"Mazumder et al., Multilingual Spoken Words Corpus, NeurIPS 2021",
        "model_revision":REVISION,"archive_sha256":[sha(a) for a in args.archive],
        "inventory":inventory,"speaker_counts":speaker_counts,"speaker_disjoint_corpus_banks":True,
        "training_overlap_unknown":True,"lesson_speaker_overlap_unknown":True,
        "human_error_labels":False,"lesson_reference":summary("lesson_reference"),
        "corpus_reference":summary("corpus_reference"),"rows":rows,"learner_grade":None},
        ensure_ascii=False,allow_nan=False))


if __name__=="__main__":
    main()
