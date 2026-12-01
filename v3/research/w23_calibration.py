"""Local-only W23 human-adjudicated calibration of the actual combined Core ML model.

No downloads, audio copies, learner history or automatic grade. Native-reviewed
source targets and blinded human occurrence labels are mandatory. Output is an
aggregate private research report; unsupported takes remain abstentions.
"""
import argparse
from collections import defaultdict
import hashlib
import json
import math
from pathlib import Path
import sys
import wave

from calibration_profile import evaluate as calibrate
from ctc_alignment import align
from dictionary_coverage import words
from phonetic_targets import validate
from whistle_adapter_export import DICTIONARY_SHA, STATUS
from whistle_inference import REVISION, CAT_REVISION, WEIGHTS_SHA

MAX_TAKES=2000
FRONTEND="raw_fbank_research_only"
REPO=Path(__file__).resolve().parents[2]


def private(path, *, exists=True):
    path=Path(path).expanduser().resolve()
    if path==REPO or REPO in path.parents or (exists and not path.exists()):
        raise ValueError("Choose existing private inputs outside the repository")
    return path


def digest(value):
    return isinstance(value,str) and len(value)==64 and all(c in "0123456789abcdef" for c in value)


def inventory(metadata, expected):
    required={"model_revision":REVISION,"cat_revision":CAT_REVISION,
              "weights_sha256":WEIGHTS_SHA,"frontend":FRONTEND,
              "tokenizer_verified":"false","learner_grade":"disabled",
              "adapter_status":STATUS,"representation":"w23_hidden_frame_adapter",
              "adapter_sha256":expected,"dictionary_sha256":DICTIONARY_SHA,
              "human_error_labels":"false","production_enabled":"false","blank_id":"0"}
    if not digest(expected) or any(metadata.get(k)!=v for k,v in required.items()):
        raise ValueError("Model metadata does not match the fixed W23 identity")
    phones=json.loads(metadata.get("phone_inventory_json","null"))
    if (not isinstance(phones,list) or not 3<=len(phones)<=128 or phones[0]!=""
            or any(not isinstance(p,str) or not p or len(p)>24 or any(c.isspace() for c in p)
                   for p in phones[1:])
            or len(set(phones))!=len(phones) or metadata.get("class_count")!=str(len(phones))):
        raise ValueError("Invalid W23 output vocabulary")
    return {p:i for i,p in enumerate(phones)}


def prepare(manifest, targets, corpus):
    validate(manifest,targets)
    source={i["id"]:i for l in manifest["lessons"] for i in l["items"]}
    reviewed={t["source_id"]:t for t in targets["targets"] if t["review_status"]=="native_reviewed"}
    if not reviewed:
        raise ValueError("No independently native-reviewed targets; draft targets are not labels")
    if corpus.get("schema")!=1 or corpus.get("sampling_protocol") not in (
            "representative_learner_cohort","case_control"):
        raise ValueError("Explicit private corpus sampling protocol required")
    takes=corpus.get("takes")
    if not isinstance(takes,list) or not 1<=len(takes)<=MAX_TAKES:
        raise ValueError("Expected bounded nonempty corpus")
    seen=set()
    files=set()
    speaker_splits={}
    lexical_splits={}
    plan=[]
    for take in takes:
        key=take.get("take_id")
        speaker=take.get("speaker_id")
        split=take.get("split")
        source_id=take.get("source_id")
        target=reviewed.get(source_id)
        audio=take.get("wav")
        if (not isinstance(key,str) or not 1<=len(key)<=128 or key in seen
                or not isinstance(speaker,str) or not 1<=len(speaker)<=128
                or split not in ("development","held_out")
                or take.get("review_status")!="blind_adjudicated"
                or take.get("provenance") not in ("explicitly_consented","licensed_public")
                or not target or source[source_id].get("referenceReview")=="practice_only"
                or not isinstance(audio,str) or Path(audio).is_absolute()
                or ".." in Path(audio).parts or audio in files):
            raise ValueError("Invalid private take identity, provenance or reviewed source")
        lexical=words(target["polish"])
        if not lexical or (speaker in speaker_splits and speaker_splits[speaker]!=split):
            raise ValueError("Speaker split leakage or absent lexical target")
        if any(w in lexical_splits and lexical_splits[w]!=split for w in lexical):
            raise ValueError("Lexical split leakage")
        speaker_splits[speaker]=split
        lexical_splits.update({w:split for w in lexical})
        variant=take.get("variant_index")
        if type(variant) is not int or not 0<=variant<len(target["variants"]):
            raise ValueError("Human reviewer must select the reference variant before inference")
        tokens=[p["token"] for p in target["variants"][variant]["phones"]]
        labels=take.get("labels")
        if (not isinstance(labels,list) or len(labels)!=len(tokens)
                or any(label not in ("correct","error","uncertain") for label in labels)):
            raise ValueError("One independent label per reference phone occurrence required")
        seen.add(key)
        files.add(audio)
        plan.append((take,target["polish"],tokens,labels))
    return plan


def read_pcm(path):
    # Bound size before loading. Keep a valid but unusable take in coverage
    # accounting instead of silently excluding it from the human-labelled set.
    if not path.is_file() or path.stat().st_size>400_000:
        raise ValueError("Audio outside private WAV bounds")
    with wave.open(str(path),"rb") as f:
        if (f.getnchannels(),f.getsampwidth(),f.getframerate(),f.getcomptype())!=(1,2,16000,"NONE"):
            raise ValueError("Expected mono signed PCM16 WAV at 16 kHz")
        n=f.getnframes()
        if not 0<n<=160000:
            raise ValueError("WAV duration outside maximum")
        raw=f.readframes(n)
        if len(raw)!=2*n:
            raise ValueError("Truncated WAV")
        return raw


def run(plan, vocab, infer, *, adapter, target_digest, protocol):
    groups=defaultdict(list)
    counts={"takes":len(plan),"aligned_takes":0,"abstained_takes":0,
            "uncertain_human_labels":0,"labelled_phone_occurrences":0}
    for take,lexical,tokens,labels in plan:
        evidence=None
        if all(token in vocab and vocab[token]!=0 for token in tokens):
            matrix=infer(take)
            if matrix is not None:
                evidence=align(matrix,[vocab[token] for token in tokens],0)
        if evidence is None:
            counts["abstained_takes"]+=1
        else:
            counts["aligned_takes"]+=1
        for index,(token,label) in enumerate(zip(tokens,labels)):
            if label=="uncertain":
                counts["uncertain_human_labels"]+=1
                continue
            counts["labelled_phone_occurrences"]+=1
            groups[token].append({
                "observation_id":take["take_id"]+":"+str(index),
                "speaker_id":take["speaker_id"],"lexical_target":lexical,
                "split":take["split"],"human_label":label,
                "margin":evidence[index].mean_competitor_margin if evidence is not None else None,
                "review_status":take["review_status"],"provenance":take["provenance"],
                "model_revision":REVISION,"adapter_sha256":adapter,
                "target_sha256":target_digest,"frontend_id":FRONTEND,
                "phone_group":token,"sampling_protocol":protocol})
    profiles=[calibrate(groups[token]) for token in sorted(groups)]
    return {"status":"W23_HUMAN_CALIBRATION_RESEARCH_ONLY",
            "model_revision":REVISION,"adapter_sha256":adapter,
            "target_sha256":target_digest,"frontend_id":FRONTEND,
            "sampling_protocol":protocol,"counts":counts,"profiles":profiles,
            "production_enabled":False,"learner_grade":None}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for key in ("package","manifest","reviewed-targets","corpus","audio-folder","output"):
        p.add_argument("--"+key,type=Path,required=True)
    p.add_argument("--adapter-sha256",required=True)
    args=p.parse_args()
    package=private(args.package)
    targets_path=private(args.reviewed_targets)
    corpus_path=private(args.corpus)
    audio_folder=private(args.audio_folder)
    output=private(args.output,exists=False)
    if output.exists() or not output.parent.is_dir():
        raise ValueError("Choose a new private report file")
    raw=targets_path.read_bytes()
    if len(raw)>4_000_000 or corpus_path.stat().st_size>8_000_000:
        raise ValueError("Target or annotation file exceeds bounds")
    manifest=json.loads(args.manifest.read_text())
    targets=json.loads(raw)
    corpus=json.loads(corpus_path.read_text())
    plan=prepare(manifest,targets,corpus)
    # Validate all file paths and duplicates before loading the model.
    wavs={}
    seen=set()
    for take,_,_,_ in plan:
        path=(audio_folder/take["wav"]).resolve()
        if audio_folder not in path.parents or not path.is_file():
            raise ValueError("Audio must be inside the explicitly selected private folder")
        if path.stat().st_size>400_000:
            raise ValueError("WAV file outside bounds")
        # Use the PCM digest when possible so differently wrapped duplicate
        # recordings cannot cross a split. Malformed files abstain later.
        try:
            pcm=read_pcm(path)
            identity=hashlib.sha256(pcm).hexdigest()
        except (ValueError,wave.Error,EOFError):
            identity=hashlib.sha256(path.read_bytes()).hexdigest()
        if identity in seen:
            raise ValueError("Duplicate recording detected")
        seen.add(identity)
        wavs[take["take_id"]]=path
    import coremltools as ct
    import numpy as np
    import torch
    import torchaudio
    model=ct.models.MLModel(str(package),compute_units=ct.ComputeUnit.CPU_ONLY)
    vocab=inventory(model.user_defined_metadata,args.adapter_sha256)
    def infer(take):
        try:
            pcm=np.frombuffer(read_pcm(wavs[take["take_id"]]),dtype="<i2").astype(np.float32)
        except (ValueError,wave.Error,EOFError):
            return None
        # Same duration and raw PCM fbank contract. Low quality is missing
        # evidence, never assigned a zero margin or wrong human label.
        if len(pcm)<9600 or not np.isfinite(pcm).all():
            return None
        if np.sqrt(np.mean((pcm.astype(np.float64)/32768.0)**2))<0.008 or np.mean(np.abs(pcm)>=32500)>0.02:
            return None
        features=torchaudio.compliance.kaldi.fbank(torch.from_numpy(pcm).unsqueeze(0),
            num_mel_bins=80,sample_frequency=16000,dither=0.0,frame_length=25.0,frame_shift=10.0)
        if not 8<=len(features)<=998:
            return None
        result=model.predict({"features":features.unsqueeze(0).numpy()})["log_probabilities"]
        if result.shape!=(1,(len(features)+3)//4,len(vocab)) or not np.isfinite(result).all():
            raise ValueError("Actual combined Core ML output violated its contract")
        return result[0].tolist()
    report=run(plan,vocab,infer,adapter=args.adapter_sha256,
               target_digest=hashlib.sha256(raw).hexdigest(),protocol=corpus["sampling_protocol"])
    import os
    fd=os.open(output,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
    with os.fdopen(fd,"w",encoding="utf-8") as f:
        json.dump(report,f,indent=2,ensure_ascii=False,allow_nan=False)
    print(json.dumps({"status":report["status"],"counts":report["counts"],
                      "phone_profiles":len(report["profiles"]),"production_enabled":False}))


if __name__=="__main__":
    main()
