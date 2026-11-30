"""Local-only desktop phoneme CTC experiment. Not a learner grade."""
import argparse
from dataclasses import asdict
import json
from pathlib import Path
import time
import wave

from ctc_alignment import align


def read_pcm(path):
    with wave.open(str(path), 'rb') as f:
        if (f.getnchannels(), f.getsampwidth(), f.getframerate()) != (1, 2, 16000):
            raise ValueError('Expected mono signed PCM16 WAV at 16 kHz')
        if not 0 < f.getnframes() <= 160000:
            raise ValueError('Expected nonempty audio of at most 10 seconds')
        raw = f.readframes(f.getnframes())
    return raw


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--model-dir', required=True, type=Path,
                   help='Explicit local copy of phoneme CTC checkpoint; never downloaded here')
    p.add_argument('--wav', required=True, type=Path)
    p.add_argument('--phone', required=True, action='append', help='Exact reviewed model vocabulary token; repeat in order')
    p.add_argument('--repeat', type=int, default=3, choices=range(1, 11))
    args = p.parse_args()
    if not args.model_dir.is_dir():
        p.error('A local model directory is required; no network fallback')
    if not 0 < len(args.phone) <= 80:
        p.error('Expected 1–80 reviewed phones')
    raw = read_pcm(args.wav)
    import numpy as np
    import torch
    from transformers import AutoProcessor, AutoModelForCTC

    start = time.perf_counter()
    processor = AutoProcessor.from_pretrained(str(args.model_dir), local_files_only=True, trust_remote_code=False)
    model = AutoModelForCTC.from_pretrained(str(args.model_dir), local_files_only=True, trust_remote_code=False).eval()
    load_ms = (time.perf_counter() - start) * 1000
    vocab = processor.tokenizer.get_vocab()
    forbidden = set(processor.tokenizer.all_special_ids)
    blank = model.config.pad_token_id
    if blank is None or blank != processor.tokenizer.pad_token_id:
        raise ValueError('Model/tokenizer CTC blank mismatch')
    if any(phone not in vocab or vocab[phone] in forbidden or vocab[phone] == blank for phone in args.phone):
        raise ValueError('Unknown/special/blank phone; do not guess token mapping')
    ids = [vocab[phone] for phone in args.phone]
    samples = np.frombuffer(raw, dtype='<i2').astype(np.float32) / 32768
    if not np.any(samples):
        raise ValueError('Silent recording; no evidence')
    runs = []
    for _ in range(args.repeat):
        start = time.perf_counter()
        inputs = processor(samples, sampling_rate=16000, return_tensors='pt')
        with torch.inference_mode():
            logits = model(**inputs).logits[0]
            log_probs = torch.log_softmax(logits, dim=-1).cpu().tolist()
        decoded = time.perf_counter()
        evidence = align(log_probs, ids, blank)
        ended = time.perf_counter()
        runs.append({'inference_ms': (decoded-start)*1000,
                     'alignment_ms': (ended-decoded)*1000,
                     'total_ms': (ended-start)*1000,
                     'evidence': [asdict(x) for x in evidence] if evidence is not None else None})
    print(json.dumps({'status': 'RESEARCH_ONLY', 'device': 'cpu', 'load_ms': load_ms,
                      'first_run_includes_warmup': True, 'runs': runs,
                      'learner_grade': None}, indent=2, allow_nan=False))


if __name__ == '__main__':
    main()
