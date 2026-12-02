"""Compare reference-smoke receipts for the identical public source cohort.

Not learner-error accuracy: reference/wrong-word margin separation and timing only.
"""
import argparse
import json
import math
from pathlib import Path
from statistics import median


def summarize(receipt):
    if receipt.get("status") != "REAL_REFERENCE_SMOKE_RESEARCH_ONLY" or receipt.get("learner_grade") is not None or receipt.get("human_labels") is not False:
        raise ValueError("Expected real reference research receipt, not grading output")
    rows = {}
    for sample in receipt["samples"]:
        word = sample["reference_text"]
        if word in rows:
            raise ValueError("Duplicate reference")
        times = sample["model_inference_ms"]
        if len(times) < 2 or any(type(t) not in (float, int) or not math.isfinite(t) or t < 0 for t in times):
            raise ValueError("Missing or invalid warm timing")
        probes = sample["unreviewed_target_probes"]
        if word not in probes or len(probes) != 2:
            raise ValueError("Expected reference and one wrong-word probe")
        wrong = next(w for w in probes if w != word)
        def high(target):
            interval = probes[target]["mean_phone_margin_range"]
            if interval is None:
                return None
            if len(interval) != 2 or any(type(v) not in (float, int) or not math.isfinite(v) for v in interval) or interval[0] > interval[1]:
                raise ValueError("Invalid margin range")
            return interval[1]
        expected, other = high(word), high(wrong)
        digest = sample.get("source_audio_sha256")
        if digest is not None and (not isinstance(digest, str) or len(digest) != 64 or any(c not in "0123456789abcdef" for c in digest)):
            raise ValueError("Invalid source audio digest")
        def seq(target):
            value = probes[target].get("best_sequence_log_probability_per_frame")
            if value is not None and (type(value) not in (float, int) or not math.isfinite(value) or value > 1e-6):
                raise ValueError("Invalid normalized sequence log probability")
            return value
        seq_expected, seq_wrong = seq(word), seq(wrong)
        rows[word] = {"wrong_target": wrong, "source_audio_sha256": digest,
                      "sequence_separation": seq_expected - seq_wrong if seq_expected is not None and seq_wrong is not None else None,
                      "warm_median_ms": median(times[1:]),
                      "expected_margin": expected, "wrong_margin": other,
                      "separation": expected - other if expected is not None and other is not None else None}
    if not rows:
        raise ValueError("Empty reference cohort")
    return rows


def compare(receipts):
    if not receipts:
        raise ValueError("No candidate receipts")
    reports = []
    cohort = None
    audio_digests = {}
    identity_verified = True
    for receipt in receipts:
        rows = summarize(receipt)
        identity = {word: row["wrong_target"] for word, row in rows.items()}
        if cohort is not None and cohort != identity:
            raise ValueError("Different reference or wrong-word cohorts")
        cohort = identity
        for word, row in rows.items():
            digest = row["source_audio_sha256"]
            if digest is None:
                identity_verified = False
            elif word in audio_digests and audio_digests[word] != digest:
                raise ValueError("Reference audio bytes differ between receipts")
            else:
                audio_digests[word] = digest
        sequences = [r["sequence_separation"] for r in rows.values() if r["sequence_separation"] is not None]
        margins = [row["separation"] for row in rows.values() if row["separation"] is not None]
        reports.append({"model_revision": receipt["model_revision"], "references": len(rows),
                        "comparable_pairs": len(margins),
                        "expected_beats_wrong": sum(x > 0 for x in margins),
                        "sequence_comparable_pairs": len(sequences),
                        "sequence_expected_beats_wrong": sum(x > 0 for x in sequences),
                        "warm_median_of_reference_medians_ms": median(r["warm_median_ms"] for r in rows.values()),
                        "references_detail": rows})
    return {"status": "RESEARCH_ONLY", "reports": reports, "learner_grade": None,
            "source_audio_identity_verified": identity_verified,
            "note": "Not native-speaker adjudication, phoneme grading or comparable iPhone latency. Compare timings only on equivalent hardware."}


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("receipts", nargs="+", type=Path)
    args = p.parse_args()
    print(json.dumps(compare([json.loads(x.read_text()) for x in args.receipts]), ensure_ascii=False, indent=2, allow_nan=False))
