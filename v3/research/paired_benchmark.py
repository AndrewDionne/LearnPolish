"""Summarize paired research probes without equating alignment with pronunciation.

Local metadata only. Never exports file paths, audio, speaker IDs or per-take scores.
A corpus split must be disjoint by speaker AND normalized lexical target.
"""
import argparse
from collections import defaultdict
import json
import math
from pathlib import Path
import unicodedata

from dictionary_coverage import words


def percentile(values, p):
    values = sorted(values)
    if not values:
        return None
    return values[max(0, math.ceil(p * len(values)) - 1)]


def valid_ms(x):
    return type(x) in (int, float) and math.isfinite(x) and x >= 0


def summarize(records):
    if not isinstance(records, list) or not records:
        raise ValueError("Empty paired corpus")
    seen = set()
    speakers, targets = defaultdict(set), defaultdict(set)
    groups = defaultdict(lambda: {"takes": 0, "aligned": 0, "warm": [], "first": [], "load": []})
    engines = None
    for row in records:
        key, speaker, split = row["take_id"], row["speaker_id"], row["split"]
        target = unicodedata.normalize("NFC", row["lexical_target"]).casefold().strip()
        if not all(isinstance(x, str) and x.strip() for x in (key, speaker, target)) or key in seen:
            raise ValueError("Invalid or duplicate take identity")
        if split not in ("development", "held_out"):
            raise ValueError("Unknown split")
        if row["sample_class"] not in ("native", "learner", "contrast_error", "noise_or_silence"):
            raise ValueError("Unknown sample class")
        if row["provenance"] not in ("licensed_public", "explicitly_consented"):
            raise ValueError("Unapproved recording provenance")
        seen.add(key)
        speakers[speaker].add(split)
        lexical_words = words(target)
        if not lexical_words:
            raise ValueError("Expected a lexical target containing Polish words")
        for word in lexical_words:
            targets[word].add(split)
        probes = row["probes"]
        current = set(probes)
        if not current or (engines is not None and current != engines):
            raise ValueError("Every take requires the same engine set (missing outcomes explicit)")
        engines = current
        for engine, probe in probes.items():
            group = groups[(split, row["sample_class"], engine)]
            group["takes"] += 1
            if probe is None:
                continue
            if probe["status"] != "RESEARCH_ONLY" or probe.get("learner_grade") is not None:
                raise ValueError("Unexpected grading or probe status")
            runs = probe["runs"]
            if not runs or not valid_ms(probe["load_ms"]):
                raise ValueError("Missing probe timings")
            group["load"].append(probe["load_ms"])
            first = runs[0]
            for run in runs:
                if not valid_ms(run["total_ms"]):
                    raise ValueError("Invalid elapsed time")
            group["first"].append(first["total_ms"])
            # One warm value per take avoids overweighting long repeated probes.
            warm = [run["total_ms"] for run in runs[1:]]
            if warm:
                group["warm"].append(percentile(warm, .5))
            if first["evidence"]:
                group["aligned"] += 1
    if any(len(s) > 1 for s in (*speakers.values(), *targets.values())):
        raise ValueError("Speaker or lexical-target leakage between corpus splits")
    if {r["split"] for r in records} != {"development", "held_out"}:
        raise ValueError("Both development and held-out splits required")
    report = []
    for (split, sample_class, engine), g in sorted(groups.items()):
        report.append({"split": split, "sample_class": sample_class, "engine": engine,
                       "takes": g["takes"], "first_run_alignment_available": g["aligned"],
                       "warm_take_count": len(g["warm"]),
                       "warm_take_median_ms_p50": percentile(g["warm"], .5),
                       "warm_take_median_ms_p95": percentile(g["warm"], .95),
                       "first_run_ms_p50": percentile(g["first"], .5),
                       "load_ms_p50": percentile(g["load"], .5)})
    return {"status": "RESEARCH_ONLY", "takes": len(seen), "groups": report,
            "quality_calibrated": False, "learner_grade": None,
            "note": "Alignment availability is not correctness; desktop timings are not iPhone latency."}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--records", required=True, type=Path)
    args = p.parse_args()
    print(json.dumps(summarize(json.loads(args.records.read_text(encoding="utf-8"))),
                     indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
