"""Compare the original 75-class Whistle model on the Polish reference cohort.

The 10-language training corpus did not include Polish. Its published
tokenizer is paired to THIS model, never to the 37-class Polish finetune.
Use exact MFA dictionary token matches; no alias substitutions or claimed
learner accuracy. Unknown phonemes/words remain unavailable.
"""
import argparse
import json
from pathlib import Path
import subprocess
import tempfile
import time
import wave

from whistle_inference import (load_encoder, sha, MULTILINGUAL_REVISION,
    MULTILINGUAL_TOKENIZER_SHA, MULTILINGUAL_WEIGHTS_SHA, CAT_REVISION)
from whistle_tokenizer import recover
from reference_smoke import select, variants, PROMPTS, CONTRAST_PROMPTS
from dictionary_coverage import dictionary
from model_inventory import compare as inventory
from ctc_alignment import align
from ctc_sequence import sequence_log_probability
from contrast_evidence import contrast_evidence


def probe(matrix, candidates, blank):
    evidence = [align(matrix,candidate,blank) for candidate in candidates]
    margins = [sum(p.mean_competitor_margin for p in v)/len(v) for v in evidence if v]
    likelihoods = [sequence_log_probability(matrix,candidate,blank) for candidate in candidates]
    scores = [v/len(matrix) for v in likelihoods if v is not None]
    return {"exact_variants":len(candidates),"aligned_variants":len(margins),
            "best_sequence_log_probability_per_frame":max(scores) if scores else None,
            "mean_phone_margin_range":[min(margins),max(margins)] if margins else None}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for key in ("model-dir","cat-source","manifest","dictionary"):
        p.add_argument("--"+key,type=Path,required=True)
    args=p.parse_args()
    import torch
    import torchaudio
    import numpy as np
    import imageio_ffmpeg
    torch.set_num_threads(2)
    tokenizer=args.model_dir/"tokenizer_mul10.tknz"
    if sha(tokenizer)!=MULTILINGUAL_TOKENIZER_SHA:
        raise ValueError("Original multilingual tokenizer digest mismatch")
    lexicon=recover(tokenizer.read_bytes(),expected_classes=75)
    vocab=lexicon["units"]
    blank=lexicon["blank"]
    excluded={blank,lexicon["unknown"]}
    reverse={v:k for k,v in vocab.items()}
    raw=args.dictionary.read_text(encoding="utf-8-sig")
    entries=dictionary(raw,upstream_mfa=True)
    manifest=json.loads(args.manifest.read_text())
    print(json.dumps({"status":"MULTILINGUAL_INVENTORY_RESEARCH_ONLY",
        "model_revision":MULTILINGUAL_REVISION,"tokenizer_sha256":MULTILINGUAL_TOKENIZER_SHA,
        "inventory":inventory(manifest,entries,vocab)},ensure_ascii=False),flush=True)
    began=time.perf_counter()
    model=load_encoder(args.cat_source,json.loads((args.model_dir/"config.json").read_text()),
                       args.model_dir/"best-3.pt",candidate="multilingual")
    load_ms=(time.perf_counter()-began)*1000
    samples=select(manifest,args.manifest.parent,PROMPTS+CONTRAST_PROMPTS)
    if set(samples)!=set(PROMPTS+CONTRAST_PROMPTS):
        raise ValueError("Incomplete original reference cohort")
    rows=[]
    with tempfile.TemporaryDirectory() as tmp:
        for prompt,path in samples.items():
            wav=Path(tmp)/"sample.wav"
            subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(),"-nostdin","-v","error","-y",
                "-i",str(path),"-ac","1","-ar","16000","-c:a","pcm_s16le",str(wav)],
                check=True,timeout=30)
            with wave.open(str(wav),"rb") as f:
                if not 0<f.getnframes()<=160000:
                    raise ValueError("Reference duration outside bounds")
                pcm=torch.from_numpy(np.frombuffer(f.readframes(f.getnframes()),dtype="<i2")
                                     .astype(np.float32)).unsqueeze(0)
            features=torchaudio.compliance.kaldi.fbank(pcm,num_mel_bins=80,
                sample_frequency=16000,dither=0.0,frame_length=25.0,frame_shift=10.0)
            times=[]
            for _ in range(3):
                started=time.perf_counter()
                with torch.inference_mode():
                    logits,lengths=model(features.unsqueeze(0),torch.tensor([len(features)],dtype=torch.long))
                    logp=torch.log_softmax(logits[0,:int(lengths[0])],dim=-1)
                times.append(round((time.perf_counter()-started)*1000,2))
            if logp.ndim!=2 or logp.shape[-1]!=75 or not torch.isfinite(logp).all():
                raise ValueError("Invalid multilingual output")
            matrix=logp.tolist()
            prediction=[]
            last=None
            for t in logp.argmax(dim=-1).tolist():
                if t!=last and t!=blank:
                    prediction.append(reverse[t])
                last=t
            wrong="nie" if prompt=="tak" else "tak"
            started=time.perf_counter()
            def candidates(text):
                return [v for v in variants(text,entries,vocab,blank)
                        if all(t not in excluded for t in v)]
            targets={t:probe(matrix,candidates(t),blank) for t in (prompt,wrong)}
            contrasts=contrast_evidence(matrix,candidates(prompt),vocab,blank)
            rows.append({"reference_text":prompt,"greedy_tokens":prediction,
                "source_audio_sha256":sha(path),"model_inference_ms":times,
                "evidence_ms":round((time.perf_counter()-started)*1000,2),
                "unreviewed_target_probes":targets,"single_token_contrasts":contrasts})
    print(json.dumps({"status":"REAL_REFERENCE_SMOKE_RESEARCH_ONLY",
        "model_revision":MULTILINGUAL_REVISION,"weights_sha256":MULTILINGUAL_WEIGHTS_SHA,
        "tokenizer_sha256":MULTILINGUAL_TOKENIZER_SHA,"dictionary_sha256":sha(args.dictionary),
        "cat_revision":CAT_REVISION,"frontend_training_parity_verified":False,
        "training_languages_include_polish":False,"model_load_ms":load_ms,"cpu_threads":2,
        "samples":[r for r in rows if r["reference_text"] in PROMPTS],
        "contrast_samples":[r for r in rows if r["reference_text"] in CONTRAST_PROMPTS],
        "learner_grade":None,"human_labels":False},ensure_ascii=False,allow_nan=False))


if __name__=="__main__":
    main()
