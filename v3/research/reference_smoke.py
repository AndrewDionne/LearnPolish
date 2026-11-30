"""Bounded real-reference audio probe for one local phoneme CTC model.

The original repository lesson recordings are reference inputs, not adjudicated
human labels. Wrong-target comparisons are deliberately mismatched text/audio,
not authentic learner errors. Outputs are research-only, never learner grades.
"""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
import time
from urllib.parse import unquote

from ctc_alignment import align
from ctc_sequence import sequence_log_probability
from contrast_evidence import contrast_evidence
from dictionary_coverage import dictionary, words
from phoneme_probe import read_pcm

PROMPTS = ("tak", "nie", "dzień dobry", "dziękuję", "proszę", "przepraszam")
# Original curated sound-lab references, not claimed minimal-pair recordings.
CONTRAST_PROMPTS = ("sto", "sześć", "siedem", "cztery", "pięć", "lublin", "łotwa")


def select(manifest, root, prompts=PROMPTS):
    result = {}
    for lesson in manifest["lessons"]:
        for item in lesson["items"]:
            prompt = item["polish"].casefold().strip(" .!?")
            audio = item.get("audio")
            if (prompt not in prompts or prompt in result or not audio or
                    item.get("referenceReview") == "practice_only"):
                continue
            if not audio.startswith("generated/audio/"):
                continue
            path = (root / unquote(audio.removeprefix("generated/"))).resolve()
            if path.is_relative_to(root.resolve()) and path.is_file() and path.suffix == ".mp3":
                result[prompt] = path
    if {"tak", "nie"} <= set(prompts) and not {"tak", "nie"} <= result.keys():
        raise ValueError("Required original reference pair not available")
    return result


def variants(prompt, entries, vocab, blank):
    # Exact upstream tokens only; no inferred phone equivalences.
    from itertools import product, islice
    alternatives = [sorted(entries.get(w, ())) for w in words(prompt)]
    if not alternatives or any(not a for a in alternatives):
        return []
    return [ids for v in islice(product(*alternatives), 64)
            if all(p in vocab and vocab[p] != blank for seq in v for p in seq)
            for ids in [[vocab[p] for seq in v for p in seq]] if 0 < len(ids) <= 80]


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--manifest", required=True, type=Path)
    p.add_argument("--dictionary", required=True, type=Path)
    p.add_argument("--model-dir", required=True, type=Path)
    p.add_argument("--revision", required=True)
    args = p.parse_args()
    import numpy as np
    import imageio_ffmpeg
    import torch
    from transformers import AutoModelForCTC, AutoProcessor
    torch.set_num_threads(2)
    manifest = json.loads(args.manifest.read_text())
    entries = dictionary(args.dictionary.read_text(encoding="utf-8-sig"), upstream_mfa=True)
    samples = select(manifest, args.manifest.parent, PROMPTS + CONTRAST_PROMPTS)
    began = time.perf_counter()
    processor = AutoProcessor.from_pretrained(args.model_dir, local_files_only=True, trust_remote_code=False)
    model = AutoModelForCTC.from_pretrained(args.model_dir, local_files_only=True, trust_remote_code=False,
                                            weights_only=True).eval()
    load_ms = (time.perf_counter() - began) * 1000
    vocab = processor.tokenizer.get_vocab()
    blank = model.config.pad_token_id
    if blank is None or blank != processor.tokenizer.pad_token_id:
        raise ValueError("Incompatible blank token")
    rows = []
    with tempfile.TemporaryDirectory() as tmp:
        for prompt, path in samples.items():
            wav = Path(tmp) / "sample.wav"
            subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), "-nostdin", "-v", "error", "-y", "-i", str(path),
                            "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le", str(wav)],
                           check=True, timeout=30)
            pcm = np.frombuffer(read_pcm(wav), dtype="<i2").astype(np.float32) / 32768
            if not np.any(pcm):
                raise ValueError("Silent source reference")
            times = []
            for _ in range(3):
                start = time.perf_counter()
                with torch.inference_mode():
                    inputs = processor(pcm, sampling_rate=16000, return_tensors="pt")
                    logp = torch.log_softmax(model(**inputs).logits[0], dim=-1).cpu()
                times.append(round((time.perf_counter() - start) * 1000, 2))
            predicted = []
            previous = None
            for token in logp.argmax(dim=-1).tolist():
                if token != previous and token != blank:
                    predicted.append(processor.tokenizer.convert_ids_to_tokens(token))
                previous = token
            contrasts = {}
            matrix = logp.tolist()
            evidence_started = time.perf_counter()
            for target in (prompt, "nie" if prompt == "tak" else "tak"):
                candidates = variants(target, entries, vocab, blank)
                results = [align(matrix, candidate, blank) for candidate in candidates]
                margins = [sum(x.mean_competitor_margin for x in ev) / len(ev)
                           for ev in results if ev]
                sequence = [sequence_log_probability(matrix, candidate, blank) for candidate in candidates]
                sequence = [x for x in sequence if x is not None]
                contrasts[target] = {"exact_variants": len(candidates),
                                     "best_sequence_log_probability_per_frame": max(sequence) / len(matrix) if sequence else None,
                                     "aligned_variants": len(margins),
                                     "mean_phone_margin_range": [min(margins), max(margins)] if margins else None}
            single_token = contrast_evidence(matrix, variants(prompt, entries, vocab, blank), vocab, blank)
            rows.append({"reference_text": prompt, "greedy_tokens": predicted,
                         "single_token_contrasts": single_token,
                         "source_audio_sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
                         "evidence_ms": round((time.perf_counter() - evidence_started) * 1000, 2),
                         "model_inference_ms": times, "unreviewed_target_probes": contrasts})
    print(json.dumps({"status": "REAL_REFERENCE_SMOKE_RESEARCH_ONLY", "model_revision": args.revision,
                      "dictionary_sha256": hashlib.sha256(args.dictionary.read_bytes()).hexdigest(),
                      "cpu_threads": 2, "model_load_ms": load_ms,
                      "samples": [r for r in rows if r["reference_text"] in PROMPTS],
                      "contrast_samples": [r for r in rows if r["reference_text"] in CONTRAST_PROMPTS],
                      "missing_contrast_references": sorted(set(CONTRAST_PROMPTS) - samples.keys()),
                      "learner_grade": None, "human_labels": False}, ensure_ascii=False, indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
