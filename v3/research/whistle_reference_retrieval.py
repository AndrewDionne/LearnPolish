"""Real reference retrieval experiment, NOT learner-error validation.

Queries are deterministic gain/tempo/noise perturbations of the same public
originals. Cross-word negatives are other source recordings. No independent
speaker, mispronunciation, or calibration evidence is implied.
"""
import argparse
import json
from pathlib import Path
import subprocess
import tempfile
import time
import wave

from whistle_inference import load_encoder, REVISION, CAT_REVISION, WEIGHTS_SHA
from reference_smoke import select, PROMPTS, CONTRAST_PROMPTS
from posterior_reference import compare


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--model-dir", type=Path, required=True)
    p.add_argument("--cat-source", type=Path, required=True)
    p.add_argument("--manifest", type=Path, required=True)
    args = p.parse_args()
    import torch
    import torchaudio
    import numpy as np
    import imageio_ffmpeg
    torch.set_num_threads(2)
    model = load_encoder(args.cat_source, json.loads((args.model_dir/"config.json").read_text()),
                         args.model_dir/"best-3.pt")
    manifest = json.loads(args.manifest.read_text())
    samples = select(manifest, args.manifest.parent, PROMPTS + CONTRAST_PROMPTS)
    if set(samples) != set(PROMPTS + CONTRAST_PROMPTS):
        raise ValueError("Incomplete public reference cohort")

    def decode(path, wav, tempo=1.0):
        command = [imageio_ffmpeg.get_ffmpeg_exe(), "-nostdin", "-v", "error", "-y",
                   "-i", str(path), "-ac", "1", "-ar", "16000"]
        if tempo != 1:
            command += ["-af", f"atempo={tempo}"]
        subprocess.run(command + ["-c:a", "pcm_s16le", str(wav)], check=True, timeout=30)
        with wave.open(str(wav), "rb") as f:
            if not 0 < f.getnframes() <= 160000:
                raise ValueError("Recording outside bounded duration")
            return np.frombuffer(f.readframes(f.getnframes()), dtype="<i2").astype(np.float32)

    def infer(pcm):
        if not 400 <= len(pcm) <= 160000 or not np.any(pcm):
            raise ValueError("Invalid reference input")
        features = torchaudio.compliance.kaldi.fbank(torch.from_numpy(pcm).unsqueeze(0),
            num_mel_bins=80, sample_frequency=16000, dither=0.0, frame_length=25.0, frame_shift=10.0)
        with torch.inference_mode():
            logits, lengths = model(features.unsqueeze(0), torch.tensor([len(features)], dtype=torch.long))
            return torch.log_softmax(logits[0,:int(lengths[0])],dim=-1).tolist()

    references, rows = {}, []
    with tempfile.TemporaryDirectory() as tmp:
        wav = Path(tmp)/"sample.wav"
        for prompt, path in samples.items():
            references[prompt] = infer(decode(path, wav))
        for index, (prompt,path) in enumerate(samples.items()):
            pcm = decode(path, wav)
            generator = np.random.default_rng(4107 + index)
            power = np.sqrt(np.mean(pcm.astype(np.float64)**2))
            noise = generator.normal(0, power / 10, len(pcm)).astype(np.float32)
            queries = {
                "half_gain": pcm * 0.5,
                "padding_200ms": np.pad(pcm, (1600,1600)),
                "tempo_085": decode(path,wav,0.85),
                "tempo_115": decode(path,wav,1.15),
                "noise_20db_nominal": np.clip(pcm+noise,-32768,32767)
            }
            for mode, query in queries.items():
                start = time.perf_counter()
                result = infer(query.astype(np.float32))
                inferred = time.perf_counter()
                outcome = compare(result, references, prompt)
                rows.append({"word":prompt,"perturbation":mode,**outcome,
                    "feature_inference_ms":round((inferred-start)*1000,2),
                    "comparison_ms":round((time.perf_counter()-inferred)*1000,2)})
    summary = {}
    for mode in sorted({r["perturbation"] for r in rows}):
        part = [r for r in rows if r["perturbation"]==mode]
        summary[mode] = {"queries":len(part),"strict_top1":sum(r["strict_top1"] is True for r in part),
            "abstained":sum(r["strict_top1"] is None for r in part)}
    print(json.dumps({"status":"SAME_RECORDING_PERTURBATION_RETRIEVAL_RESEARCH_ONLY",
        "revision":REVISION,"source_revision":CAT_REVISION,"weights_sha256":WEIGHTS_SHA,
        "frontend":"raw_fbank","same_recording_queries":True,
        "independent_speakers":False,"human_error_labels":False,
        "reference_count":len(references),"summary":summary,"rows":rows,"learner_grade":None},
        ensure_ascii=False,allow_nan=False))


if __name__=="__main__":
    main()
