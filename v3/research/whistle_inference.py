"""Real local CAT Conformer inference for the pinned Whistle Polish checkpoint.

Only pinned upstream encoder/layer Python files are used, not CAT training
entrypoints or arbitrary remote configuration execution. The 80-bin Kaldi
frontend is a documented research candidate; parity with original training
preprocessing has not been witnessed. Outputs are not learner grades.
"""
import argparse
from collections import OrderedDict
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import types

from ctc_alignment import align
from ctc_sequence import sequence_log_probability
from dictionary_coverage import words
from reference_smoke import select, PROMPTS, CONTRAST_PROMPTS
from whistle_tokenizer import recover

REVISION = "1d423046de603e89d7b16a8bc98f2721510f0f5c"
CAT_REVISION = "1b77bc21f7a5faac5e47f6bc4445f23ebf0e0633"
WEIGHTS_SHA = "dbfbdfa7c15cae04acd9151da7ddee28774c0578a54f4c0cf35989b46e16e2a8"
SOURCE_BLOBS = {"layer":"73c1f20826f777511ca8cc62f41b4839ca90997a",
                "encoder":"0b09865b629f36b06e6044cb0de0b72847cae9ee"}
EXPECTED_CONFIG = {"num_cells":14,"idim":80,"hdim":512,"conv":"vgg2l",
                   "num_heads":4,"kernel_size":15,"num_classes":37}


def sha(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


MULTILINGUAL_REVISION = "83add32935aeefac3a5fed910283e975fe946116"
MULTILINGUAL_WEIGHTS_SHA = "cc9f3afad4d6ce75dfadcda2b14fd884d72485fbaa1b30c85daeb4fb476b757d"
MULTILINGUAL_TOKENIZER_SHA = "4be8c9593ae6afc772067554022481c53dc5ea2cd889d1036e992bb02c493130"


def load_encoder(source, config, weights, *, candidate="polish"):
    import torch
    if candidate not in ("polish", "multilingual"):
        raise ValueError("Unknown pinned candidate")
    expected = EXPECTED_CONFIG if candidate == "polish" else {**EXPECTED_CONFIG, "num_classes":75}
    digest = WEIGHTS_SHA if candidate == "polish" else MULTILINGUAL_WEIGHTS_SHA
    if config.get("encoder") != {"type": "ConformerNet", "kwargs": expected}:
        raise ValueError("Unexpected pinned encoder configuration")
    if sha(weights) != digest:
        raise ValueError("Checkpoint digest mismatch")
    # Load only the two pinned, inspected upstream modules. Avoid CAT's package
    # initializers, which import unrelated training/decoder dependencies.
    package = types.ModuleType("_ptp_cat_encoder")
    package.__path__ = [str(source.resolve())]
    sys.modules[package.__name__] = package
    for name in ("layer", "encoder"):
        raw = (source / (name + ".py")).read_bytes()
        identity = hashlib.sha1(b"blob " + str(len(raw)).encode() + b"\0" + raw).hexdigest()
        if identity != SOURCE_BLOBS[name]:
            raise ValueError("Upstream encoder source digest mismatch: " + name)
        spec = importlib.util.spec_from_file_location(
            package.__name__ + "." + name, source / (name + ".py"))
        module = importlib.util.module_from_spec(spec)
        sys.modules[spec.name] = module
        setattr(package, name, module)
        spec.loader.exec_module(module)
    model = package.encoder.ConformerNet(**expected).eval()
    unsafe = set(torch.serialization.get_unsafe_globals_in_checkpoint(weights))
    if unsafe - {"typing.OrderedDict"}:
        raise ValueError("Unexpected checkpoint serialization globals")
    with torch.serialization.safe_globals([(OrderedDict, "typing.OrderedDict")]):
        state = torch.load(weights, map_location="cpu", weights_only=True)["model"]
    prefix = "module.encoder."
    if not state or any(not k.startswith(prefix) for k in state):
        raise ValueError("Unexpected checkpoint tensor namespace")
    model.load_state_dict({k[len(prefix):]: v for k,v in state.items()}, strict=True)
    return model


def target_ids(text, lexicon):
    tokens = []
    lexical = words(text)
    for word in lexical:
        ids = lexicon["word_to_ids"].get(word)
        if not ids or any(i in (lexicon["blank"], lexicon["unknown"]) for i in ids):
            return None
        tokens.extend(ids)
    return tokens if 0 < len(tokens) <= 80 else None


def probe(matrix, ids, blank):
    if ids is None:
        return {"exact_variants": 0, "aligned_variants": 0,
                "best_sequence_log_probability_per_frame": None, "mean_phone_margin_range": None}
    evidence = align(matrix, ids, blank)
    seq = sequence_log_probability(matrix, ids, blank)
    margin = sum(x.mean_competitor_margin for x in evidence)/len(evidence) if evidence else None
    return {"exact_variants": 1, "aligned_variants": int(evidence is not None),
            "best_sequence_log_probability_per_frame": seq/len(matrix) if seq is not None else None,
            "mean_phone_margin_range": [margin,margin] if margin is not None else None}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--model-dir", type=Path, required=True)
    p.add_argument("--cat-source", type=Path, required=True)
    p.add_argument("--manifest", type=Path, required=True)
    p.add_argument("--tokenizer", type=Path, help="Explicit validated tokenizer paired to this checkpoint")
    args = p.parse_args()
    import torch
    import torchaudio
    import imageio_ffmpeg
    import numpy as np
    import wave
    torch.set_num_threads(2)
    started = time.perf_counter()
    lexicon = recover(args.tokenizer.read_bytes()) if args.tokenizer else None
    config = json.loads((args.model_dir/"config.json").read_text())
    model = load_encoder(args.cat_source, config, args.model_dir/"best-3.pt")
    load_ms = (time.perf_counter()-started)*1000
    reverse = {v:k for k,v in lexicon["units"].items()} if lexicon else {}
    blank = lexicon["blank"] if lexicon else 0
    manifest = json.loads(args.manifest.read_text())
    samples = select(manifest, args.manifest.parent, PROMPTS + CONTRAST_PROMPTS)
    reports = {}
    # Compare raw Kaldi features and utterance mean normalization separately.
    # Do not select a production frontend using this tiny reference cohort.
    with tempfile.TemporaryDirectory() as tmp:
        for prompt,path in samples.items():
            wav = Path(tmp)/"sample.wav"
            subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), "-nostdin", "-v", "error", "-y",
                            "-i", str(path), "-ac","1","-ar","16000","-c:a","pcm_s16le",str(wav)],
                           check=True,timeout=30)
            with wave.open(str(wav),"rb") as f:
                if not 0 < f.getnframes() <= 160000:
                    raise ValueError("Reference recording outside bounded probe duration")
                pcm = torch.from_numpy(np.frombuffer(f.readframes(f.getnframes()),dtype="<i2").astype(np.float32)).unsqueeze(0)
            if not pcm.any():
                raise ValueError("Silent reference")
            feature_started = time.perf_counter()
            features = torchaudio.compliance.kaldi.fbank(pcm, num_mel_bins=80, sample_frequency=16000,
                                                        dither=0.0, frame_length=25.0, frame_shift=10.0)
            feature_ms = (time.perf_counter()-feature_started)*1000
            if features.ndim != 2 or features.shape[1] != 80 or features.shape[0] < 8:
                raise ValueError("Invalid feature shape")
            for mode in ("raw_fbank","utterance_mean"):
                feat = features if mode=="raw_fbank" else features-features.mean(dim=0,keepdim=True)
                x = feat.unsqueeze(0)
                lens = torch.tensor([feat.shape[0]],dtype=torch.long)
                times=[]
                for _ in range(3):
                    begin=time.perf_counter()
                    with torch.inference_mode():
                        logits,outlens=model(x,lens)
                        matrix_tensor=torch.log_softmax(logits[0,:int(outlens[0])],dim=-1)
                    times.append(round((time.perf_counter()-begin)*1000,2))
                if matrix_tensor.ndim != 2 or matrix_tensor.shape[1] != 37 or not torch.isfinite(matrix_tensor).all():
                    raise ValueError("Invalid 37-class encoder output")
                matrix=matrix_tensor.tolist()
                prediction=[]
                previous=None
                for token in matrix_tensor.argmax(dim=-1).tolist():
                    if token != previous and token != blank:
                        prediction.append(reverse[token] if lexicon else token)
                    previous=token
                wrong="nie" if prompt=="tak" else "tak"
                evidence_started=time.perf_counter()
                targets={target:probe(matrix,target_ids(target,lexicon),blank) for target in (prompt,wrong)} if lexicon else {}
                row={"reference_text":prompt,"source_audio_sha256":sha(path),
                     "greedy_tokens":prediction if lexicon else None,
                     "unlabelled_argmax_classes":prediction if lexicon is None else None,
                     "target_tokens":[reverse[i] for i in (target_ids(prompt,lexicon) or [])] if lexicon else None,
                     "feature_ms":round(feature_ms,2),"model_inference_ms":times,
                     "evidence_ms":round((time.perf_counter()-evidence_started)*1000,2),
                     "unreviewed_target_probes":targets}
                reports.setdefault(mode,[]).append(row)
    for mode,rows in reports.items():
        print(json.dumps({"status":"REAL_REFERENCE_SMOKE_RESEARCH_ONLY" if lexicon else "WHISTLE_UNLABELLED_ENCODER_RESEARCH_ONLY",
                         "model_revision":REVISION+":"+mode,"cat_revision":CAT_REVISION,
                         "frontend_training_parity_verified":False,
                         "tokenizer_identity_established":lexicon is not None,
                         "model_load_ms":load_ms,"cpu_threads":2,
                         "samples":[r for r in rows if r["reference_text"] in PROMPTS],
                         "contrast_samples":[r for r in rows if r["reference_text"] in CONTRAST_PROMPTS],
                         "learner_grade":None,"human_labels":False},ensure_ascii=False,allow_nan=False))


if __name__=="__main__":
    main()
