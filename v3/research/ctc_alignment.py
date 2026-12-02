"""Research-only CTC Viterbi alignment; no learner grade or model dependency."""
from dataclasses import dataclass
import math


@dataclass(frozen=True)
class PhoneEvidence:
    token: int
    first_frame: int
    end_frame: int  # exclusive
    mean_log_probability: float
    mean_competitor_margin: float


def align(log_probs, targets, blank):
    """Align expected model-token IDs to frame log probabilities, or return None.

    Input is log-softmax output, NOT raw logits. Forced alignment is not proof
    of correct pronunciation. Margins exclude blank and are uncalibrated.
    """
    t, n = len(log_probs), len(targets)
    if not 0 < t <= 2000 or not 0 < n <= 80:
        return None
    vocab = len(log_probs[0])
    if not 3 <= vocab <= 1024 or not 0 <= blank < vocab:
        return None
    if any(not isinstance(k, int) or k == blank or not 0 <= k < vocab for k in targets):
        return None
    for row in log_probs:
        if len(row) != vocab or any(not math.isfinite(x) or x > 1e-6 for x in row):
            return None
        if abs(sum(math.exp(x) for x in row) - 1) > 1e-3:
            return None
    states = [blank]
    for token in targets:
        states.extend((token, blank))
    m = len(states)
    neg = -math.inf
    prev = [neg] * m
    prev[0], prev[1] = log_probs[0][blank], log_probs[0][targets[0]]
    back = [[-1] * m for _ in range(t)]
    for frame in range(1, t):
        curr = [neg] * m
        for s, token in enumerate(states):
            choices = [s]
            if s >= 1:
                choices.append(s - 1)
            if s >= 2 and token != blank and token != states[s - 2]:
                choices.append(s - 2)
            p = max(choices, key=lambda k: prev[k])
            if prev[p] != neg:
                curr[s] = prev[p] + log_probs[frame][token]
                back[frame][s] = p
        prev = curr
    state = max((m - 1, m - 2), key=lambda s: prev[s])
    if prev[state] == neg:
        return None
    frames = [[] for _ in targets]
    for frame in range(t - 1, -1, -1):
        if state % 2:
            frames[state // 2].append(frame)
        if frame:
            state = back[frame][state]
            if state < 0:
                return None
    evidence = []
    for token, used in zip(targets, frames):
        if not used:
            return None
        probs = [log_probs[f][token] for f in used]
        margins = [log_probs[f][token] - max(x for k, x in enumerate(log_probs[f])
                   if k not in (blank, token)) for f in used]
        evidence.append(PhoneEvidence(token, min(used), max(used) + 1,
                                      sum(probs) / len(used), sum(margins) / len(used)))
    return evidence


def self_test():
    def row(*probabilities):
        return [math.log(p) for p in probabilities]
    a, b, silence = row(.05, .9, .05), row(.05, .05, .9), row(.9, .05, .05)
    good = align([a, silence, b], [1, 2], 0)
    assert [(x.first_frame, x.end_frame) for x in good] == [(0, 1), (2, 3)]
    assert all(x.mean_competitor_margin > 0 for x in good)
    wrong = align([b], [1], 0)
    assert wrong[0].mean_competitor_margin < 0  # forcing target did not prove accuracy
    assert align([a, a], [1, 1], 0) is None  # repeats require intervening blank
    repeated = align([a, silence, a], [1, 1], 0)
    assert [(x.first_frame, x.end_frame) for x in repeated] == [(0, 1), (2, 3)]
    assert align([], [1], 0) is None
    assert align([a], [0], 0) is None
    assert align([[0, 0, 0]], [1], 0) is None
    assert align([a, [float('nan'), 0, 0]], [1], 0) is None
    assert align([a], [1, 2], 0) is None
    assert align([a, b], [1, 2], 0) == align([a, b], [1, 2], 0)
    print('CTC ALIGNMENT SYNTHETIC SELF-TEST PASS (not acoustic validation)')


if __name__ == '__main__':
    self_test()
