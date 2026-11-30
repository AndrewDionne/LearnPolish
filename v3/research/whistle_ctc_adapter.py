"""Train a NEW small CTC adapter on frozen unlabelled Polish encoder outputs.

This does not recover the original tokenizer or label actual learner errors.
Targets are single-variant MFA dictionary pronunciations of public MSWC words.
Split by BOTH word and speaker before learning; holdout is never used to fit
normalization, vocabulary, weights, epoch count or thresholds. No weights or
recordings are published. Base model's overlap with MSWC is unknown.
"""
import argparse
from collections import defaultdict
import csv
import io
import json
from pathlib import Path, PurePosixPath
import random
import subprocess
import tarfile
import tempfile
import time
import wave

from dictionary_coverage import dictionary, normalize, words
from whistle_cross_recording import (cohort, clip_key, digest, DATASET_REVISION,
                                    MAX_SPLIT_BYTES)
from whistle_inference import load_encoder, REVISION, sha
from reference_smoke import PROMPTS, CONTRAST_PROMPTS

CAPS = {"development": 4, "held_out": 4}
LIMITS = {"development": 100, "held_out": 40}
MINIMUM = {"development": 40, "held_out": 15}
SEED = 4107
EPOCHS = 24


def role(value, namespace):
    return "held_out" if int(digest(namespace + value), 16) % 4 == 0 else "development"


def minimum_frames(ids):
    return len(ids) + sum(a == b for a, b in zip(ids, ids[1:]))


def edit_distance(a, b):
    previous = list(range(len(b)+1))
    for i, x in enumerate(a, 1):
        row = [i]
        for j, y in enumerate(b, 1):
            row.append(min(row[-1]+1, previous[j]+1, previous[j-1]+int(x!=y)))
        previous = row
    return previous[-1]


def select_metadata(archive, entries, lesson_words):
    if not 0 < archive.stat().st_size <= MAX_SPLIT_BYTES:
        raise ValueError("Invalid metadata archive")
    previous_public = set(PROMPTS+CONTRAST_PROMPTS)
    eligible = {word: next(iter(targets)) for word, targets in entries.items()
                if len(targets)==1 and 2 <= len(next(iter(targets))) <= 12}
    # Every word has a single predetermined split; same for every speaker.
    # Previous exploratory cohort is held out from adapter fitting.
    def word_role(word):
        return "held_out" if word in previous_public else role(word,"ptp-adapter-word-v1:")
    by_word=defaultdict(set)
    records={}
    found=False
    with tarfile.open(archive,"r:gz") as tar:
        for member in tar:
            if not member.isfile() or PurePosixPath(member.name).name!="test.csv":
                continue
            if found or member.size>MAX_SPLIT_BYTES:
                raise ValueError("Unexpected metadata archive member")
            found=True
            reader=csv.reader(io.TextIOWrapper(tar.extractfile(member),encoding="utf-8-sig"))
            next(reader,None)
            for row in reader:
                if len(row)!=5:
                    raise ValueError("Unexpected metadata schema")
                path,word,valid,speaker,_gender=row
                word=normalize(word.strip())
                if (word not in eligible or valid.strip().lower() not in ("true","1")
                        or not speaker or speaker.upper()=="NA"):
                    continue
                split=word_role(word)
                if role(speaker,"ptp-adapter-speaker-v1:")!=split:
                    continue
                key=clip_key(path)
                if key in records or len(records)>=500_000:
                    raise ValueError("Duplicate or excess metadata")
                records[key]=(word,split,speaker)
                by_word[word].add(speaker)
    if not found:
        raise ValueError("Missing test metadata")
    selected={}
    for split,limit in LIMITS.items():
        candidates=[w for w,speakers in by_word.items()
                    if word_role(w)==split and len(speakers)>=3]
        # Prioritize actual source curriculum, then a fixed hash. No model
        # predictions, word-level success, or held-out accuracy used here.
        candidates.sort(key=lambda w:(w not in lesson_words,digest("ptp-adapter-select-v1:"+w)))
        selected[split]=candidates[:limit]
    wanted=set(selected["development"]+selected["held_out"])
    return {k:v for k,v in records.items() if v[0] in wanted},selected,eligible


def greedy(ids):
    result=[]
    previous=None
    for value in ids:
        if value!=previous and value!=0:
            result.append(value)
        previous=value
    return result


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for key in ("model-dir","cat-source","manifest","dictionary","splits","archive"):
        p.add_argument("--"+key,type=Path,required=True)
    args=p.parse_args()
    import torch
    import torchaudio
    import numpy as np
    import imageio_ffmpeg
    import torch.nn.functional as F
    from torch import nn
    torch.set_num_threads(2)
    torch.manual_seed(SEED)
    manifest=json.loads(args.manifest.read_text())
    lesson_words={w for lesson in manifest["lessons"] for item in lesson["items"]
                  for w in words(item["polish"])}
    entries=dictionary(args.dictionary.read_text(encoding="utf-8-sig"),upstream_mfa=True)
    lookup,selected,targets=select_metadata(args.splits,entries,lesson_words)
    base={"dataset_revision":DATASET_REVISION,"dataset_license":"CC-BY-4.0",
          "dictionary_sha256":sha(args.dictionary),"archive_sha256":sha(args.archive),
          "base_model_revision":REVISION,"base_training_overlap_unknown":True,
          "dictionary_targets_not_actual_realized_phones":True,"human_error_labels":False,
          "learner_grade":None,"production_enabled":False}
    if any(len(selected[s])<MINIMUM[s] for s in CAPS):
        print(json.dumps({**base,"status":"INSUFFICIENT_ADAPTER_METADATA",
                          "selected_words":{s:len(v) for s,v in selected.items()}}))
        return
    pools,speaker_counts=cohort([args.archive],lookup,caps=CAPS)
    if any(len([w for w in selected[s] if len(pools[(w,s)])>=3])<MINIMUM[s] for s in CAPS):
        print(json.dumps({**base,"status":"INSUFFICIENT_ADAPTER_AUDIO",
                          "speaker_counts":speaker_counts}))
        return
    model=load_encoder(args.cat_source,json.loads((args.model_dir/"config.json").read_text()),
                       args.model_dir/"best-3.pt")
    rows={s:[] for s in CAPS}
    missing={s:0 for s in CAPS}
    with tempfile.TemporaryDirectory() as tmp:
        wav=Path(tmp)/"clip.wav"
        for split in CAPS:
            for word in selected[split]:
                for _,suffix,data in pools[(word,split)].values():
                    path=Path(tmp)/("source"+suffix)
                    path.write_bytes(data)
                    subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(),"-nostdin","-v","error","-y",
                        "-i",str(path),"-ac","1","-ar","16000","-c:a","pcm_s16le",str(wav)],
                        check=True,timeout=15,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
                    with wave.open(str(wav),"rb") as f:
                        if not 1600<=f.getnframes()<=160000:
                            missing[split]+=1
                            continue
                        pcm=torch.from_numpy(np.frombuffer(f.readframes(f.getnframes()),dtype="<i2")
                                             .astype(np.float32)).unsqueeze(0)
                    if not pcm.any():
                        missing[split]+=1
                        continue
                    feat=torchaudio.compliance.kaldi.fbank(pcm,num_mel_bins=80,
                          sample_frequency=16000,dither=0.0,frame_length=25.0,frame_shift=10.0)
                    with torch.no_grad():
                        logits,lens=model(feat.unsqueeze(0),torch.tensor([len(feat)],dtype=torch.long))
                        output=torch.log_softmax(logits[0,:int(lens[0])],dim=-1).clamp(min=-30)
                    if (output.ndim!=2 or output.shape[1]!=37 or not torch.isfinite(output).all()
                            or len(output)<minimum_frames(targets[word])):
                        missing[split]+=1
                        continue
                    rows[split].append((word,output))
    support={s:{"recordings":len(part),"words":len({w for w,_ in part}),
                "unusable_recordings":missing[s]} for s,part in rows.items()}
    if any(support[s]["words"]<MINIMUM[s] for s in CAPS):
        print(json.dumps({**base,"status":"INSUFFICIENT_ADAPTER_FEATURES","support":support}))
        return
    train,held=rows["development"],rows["held_out"]
    if {w for w,_ in train}&{w for w,_ in held}:
        raise ValueError("Lexical leakage")
    phones=sorted({phone for word,_ in train for phone in targets[word]})
    vocab={phone:i+1 for i,phone in enumerate(phones)}
    frames=torch.cat([x for _,x in train])
    mean=frames.mean(dim=0)
    std=frames.std(dim=0,unbiased=False).clamp(min=0.1)
    def feature(x,orderless):
        normalized=(x-mean)/std
        return normalized.mean(dim=0,keepdim=True).expand_as(normalized) if orderless else normalized
    def ids(word):
        return [vocab[p] for p in targets[word]] if all(p in vocab for p in targets[word]) else None

    def fit(orderless):
        torch.manual_seed(SEED)
        rng=random.Random(SEED)
        adapter=nn.Sequential(nn.Linear(37,64),nn.ReLU(),nn.Linear(64,len(vocab)+1))
        optimizer=torch.optim.AdamW(adapter.parameters(),lr=0.003)
        order=list(range(len(train)))
        start=time.perf_counter()
        for epoch in range(EPOCHS):
            rng.shuffle(order)
            for i in range(0,len(order),16):
                batch=[train[j] for j in order[i:i+16]]
                sequences=[feature(x,orderless) for _,x in batch]
                labels=[ids(w) for w,_ in batch]
                padded=nn.utils.rnn.pad_sequence(sequences,batch_first=True)
                output=F.log_softmax(adapter(padded),dim=-1).transpose(0,1)
                loss=F.ctc_loss(output,torch.tensor([v for seq in labels for v in seq]),
                    torch.tensor([len(x) for x in sequences]),torch.tensor([len(x) for x in labels]),
                    blank=0,reduction="mean",zero_infinity=False)
                if not torch.isfinite(loss):
                    raise ValueError("Nonfinite training loss")
                optimizer.zero_grad()
                loss.backward()
                optimizer.step()
        fit_ms=(time.perf_counter()-start)*1000
        def evaluate(part):
            edits=0
            reference_phones=0
            exact=0
            covered=0
            unknown=0
            started=time.perf_counter()
            with torch.no_grad():
                for word,x in part:
                    expected=ids(word)
                    if expected is None:
                        unknown+=1
                        continue
                    predicted=greedy(adapter(feature(x,orderless)).argmax(dim=-1).tolist())
                    edits+=edit_distance(predicted,expected)
                    reference_phones+=len(expected)
                    exact+=predicted==expected
                    covered+=1
            return {"recordings":len(part),"covered":covered,"unseen_phone_abstained":unknown,
                    "phone_edit_distance":edits,"reference_phones":reference_phones,
                    "dictionary_phone_error_rate":edits/reference_phones if reference_phones else None,
                    "exact_sequences":exact,"evaluation_ms":round((time.perf_counter()-started)*1000,2)}
        return {"parameters":sum(p.numel() for p in adapter.parameters()),"fit_ms":round(fit_ms,2),
                "development":evaluate(train),"held_out":evaluate(held)}
    # Fixed independent control: remove all temporal information but keep
    # utterance-average logits and length. It cannot learn alignment by order.
    temporal=fit(False)
    orderless=fit(True)
    print(json.dumps({**base,"status":"NEW_CTC_ADAPTER_RESEARCH_ONLY",
        "speaker_disjoint":True,"lexical_disjoint":True,"speaker_counts":speaker_counts,
        "support":support,"fixed_epochs":EPOCHS,"phone_inventory_count":len(phones),
        "temporal":temporal,"orderless_control":orderless,
        "original_tokenizer_recovered":False,"weights_exported":False},
        ensure_ascii=False,allow_nan=False))


if __name__=="__main__":
    main()
