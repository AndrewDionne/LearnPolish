"""Research-only calibration of phone margins against independent human labels.

Thresholds are exploratory; this module never emits learner grades or enables UI.
Development and held-out sets must already be speaker/word-disjoint.
"""
from collections import defaultdict
import argparse
import json
import math
from pathlib import Path

from dictionary_coverage import words


def metrics(rows, threshold):
    counts = {"correct_accepted": 0, "correct_flagged": 0,
              "error_accepted": 0, "error_flagged": 0, "inconclusive": 0}
    for row in rows:
        margin = row["margin"]
        if margin is None:
            counts["inconclusive"] += 1
        else:
            outcome = "accepted" if margin >= threshold else "flagged"
            counts[row["human_label"] + "_" + outcome] += 1
    c = counts["correct_accepted"] + counts["correct_flagged"]
    e = counts["error_accepted"] + counts["error_flagged"]
    return {**counts, "coverage": (c + e) / len(rows) if rows else None,
            "false_correction_rate": counts["correct_flagged"] / c if c else None,
            "error_detection_rate": counts["error_flagged"] / e if e else None}


def evaluate(rows, max_false_correction=0.1, minimum_per_label=20):
    if not 0 <= max_false_correction < 1 or minimum_per_label < 1:
        raise ValueError("Invalid exploratory calibration policy")
    seen, speakers, lexical = set(), defaultdict(set), defaultdict(set)
    by_split = defaultdict(list)
    stratum = None
    for row in rows:
        key, split = row["observation_id"], row["split"]
        if not isinstance(key, str) or not key.strip() or key in seen:
            raise ValueError("Invalid or duplicate observation")
        seen.add(key)
        current = (row["model_revision"], row["phone_group"])
        if any(not isinstance(v, str) or not v.strip() for v in current):
            raise ValueError("Explicit model revision and phone group required")
        if stratum is not None and current != stratum:
            raise ValueError("Do not pool incompatible model or phone strata")
        stratum = current
        if split not in ("development", "held_out"):
            raise ValueError("Invalid split")
        if row["human_label"] not in ("correct", "error"):
            raise ValueError("Expected independent adjudicated label")
        if row["review_status"] != "blind_adjudicated":
            raise ValueError("Independent blinded review required")
        if row["provenance"] not in ("licensed_public", "explicitly_consented"):
            raise ValueError("Recording provenance not authorized")
        if not isinstance(row["speaker_id"], str) or not row["speaker_id"].strip():
            raise ValueError("Missing speaker identity")
        speakers[row["speaker_id"]].add(split)
        w = words(row["lexical_target"])
        if not w:
            raise ValueError("Missing lexical target")
        for word in w:
            lexical[word].add(split)
        margin = row["margin"]
        if margin is not None and (type(margin) not in (int, float) or not math.isfinite(margin)):
            raise ValueError("Invalid uncalibrated margin")
        by_split[split].append(row)
    if any(len(s) > 1 for s in (*speakers.values(), *lexical.values())):
        raise ValueError("Speaker or lexical leakage")
    dev, held = by_split["development"], by_split["held_out"]
    result = {"status": "RESEARCH_ONLY", "learner_grade": None,
              "model_revision": stratum[0] if stratum else None,
              "phone_group": stratum[1] if stratum else None,
              "threshold": None, "development": None, "held_out": None,
              "reason": "Insufficient independently labeled observations"}
    for part in (dev, held):
        if any(sum(r["human_label"] == label and r["margin"] is not None for r in part)
               < minimum_per_label for label in ("correct", "error")):
            return result
    # Optimize only on development; never select by held-out performance.
    thresholds = sorted({r["margin"] for r in dev if r["margin"] is not None})
    feasible = []
    for threshold in thresholds:
        m = metrics(dev, threshold)
        if m["false_correction_rate"] <= max_false_correction:
            feasible.append((m["error_detection_rate"], -m["false_correction_rate"], threshold))
    if not feasible:
        result["reason"] = "No candidate meets development false-correction constraint"
        return result
    _, _, threshold = max(feasible)
    result.update(threshold=threshold, development=metrics(dev, threshold),
                  held_out=metrics(held, threshold),
                  reason="Exploratory threshold; not validated or approved for learner grading")
    return result


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--observations", required=True, type=Path)
    args = p.parse_args()
    print(json.dumps(evaluate(json.loads(args.observations.read_text(encoding="utf-8"))),
                     indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
