"""Research-only posterior reference comparison without a phoneme dictionary.

The class coordinates must come from the SAME model revision and frontend.
No class is assigned a phoneme name. This measures similarity to an exemplar,
not articulation quality. Blank filtering, metric and thresholds are fixed
before evaluating the public reference cohort, not tuned to its outcomes.
"""
import math

MAX_FRAMES = 250
MIN_NONBLANK_MASS = 0.20
GAP_PENALTY = 0.15


def speech_vectors(matrix, blank=0):
    """Square-root probability vectors for nonblank-dominant evidence frames."""
    if not 0 < len(matrix) <= MAX_FRAMES or not matrix[0]:
        raise ValueError("Invalid frame count")
    width = len(matrix[0])
    if not 3 <= width <= 1024 or not 0 <= blank < width:
        raise ValueError("Invalid class inventory")
    vectors = []
    for row in matrix:
        if len(row) != width or any(not math.isfinite(v) or v > 1e-6 for v in row):
            raise ValueError("Invalid posterior row")
        probabilities = [math.exp(v) for v in row]
        if abs(sum(probabilities) - 1) > 0.001:
            raise ValueError("Expected normalized log probabilities")
        speech = sum(v for i, v in enumerate(probabilities) if i != blank)
        if speech >= MIN_NONBLANK_MASS:
            vectors.append(tuple(math.sqrt(v / speech) for i, v in enumerate(probabilities)
                                 if i != blank))
    return vectors


def distance(a, b):
    """Bounded dynamic time warping, squared Hellinger plus gap penalty.

    A horizontal/vertical step can accommodate tempo variation, but penalizes
    unlimited stretching. Normalize by max source length, not chosen path
    length, so the denominator cannot be gamed by a longer alignment.
    """
    if not a or not b:
        return None
    if max(len(a), len(b)) > MAX_FRAMES or len(a[0]) != len(b[0]):
        raise ValueError("Incompatible reference vectors")
    previous = [math.inf] * (len(b) + 1)
    previous[0] = 0.0
    for av in a:
        current = [math.inf] * (len(b) + 1)
        for j, bv in enumerate(b, 1):
            cost = min(1.0, max(0.0, 1.0 - sum(x*y for x,y in zip(av,bv))))
            current[j] = cost + min(previous[j-1], previous[j] + GAP_PENALTY,
                                    current[j-1] + GAP_PENALTY)
        previous = current
    return previous[-1] / max(len(a), len(b))


def rank(query, references, blank=0):
    q = speech_vectors(query, blank)
    if not q:
        return []
    results = []
    for name, reference in references.items():
        value = distance(q, speech_vectors(reference, blank))
        if value is not None:
            results.append({"reference":name, "distance":value})
    return sorted(results, key=lambda r: (r["distance"], r["reference"]))


def compare(query, references, expected, blank=0):
    """A tie does not count as correct top-1 retrieval."""
    if expected not in references:
        raise ValueError("Expected reference is missing")
    scores = rank(query, references, blank)
    target = next((r["distance"] for r in scores if r["reference"] == expected), None)
    wrong = next((r for r in scores if r["reference"] != expected), None)
    return {"expected_distance":target,
            "nearest_other":wrong["reference"] if wrong else None,
            "nearest_other_distance":wrong["distance"] if wrong else None,
            "strict_top1":target < wrong["distance"] - 1e-9
                if target is not None and wrong else None,
            "scored_reference_count":len(scores)}
