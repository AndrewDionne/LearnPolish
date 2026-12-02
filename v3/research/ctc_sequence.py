"""CTC sequence log probability, summing valid alignment paths.

Research evidence only. Raw sequence likelihood is length- and model-dependent,
not a calibrated pronunciation score. No threshold or learner grade here.
"""
import math


def logsumexp(values):
    top = max(values)
    if top == -math.inf:
        return top
    return top + math.log(sum(math.exp(x - top) for x in values))


def sequence_log_probability(log_probs, targets, blank):
    t, n = len(log_probs), len(targets)
    if not 0 < t <= 2000 or not 0 < n <= 80:
        return None
    vocab = len(log_probs[0])
    if not 3 <= vocab <= 1024 or type(blank) is not int or not 0 <= blank < vocab:
        return None
    if any(type(k) is not int or k == blank or not 0 <= k < vocab for k in targets):
        return None
    for row in log_probs:
        if len(row) != vocab or any(not math.isfinite(x) or x > 1e-6 for x in row):
            return None
        if abs(sum(math.exp(x) for x in row) - 1) > 1e-3:
            return None
    states = [blank]
    for token in targets:
        states.extend((token, blank))
    neg = -math.inf
    prev = [neg] * len(states)
    prev[0], prev[1] = log_probs[0][blank], log_probs[0][targets[0]]
    for row in log_probs[1:]:
        curr = [neg] * len(states)
        for s, token in enumerate(states):
            incoming = [prev[s]]
            if s > 0:
                incoming.append(prev[s - 1])
            if s > 1 and token != blank and token != states[s - 2]:
                incoming.append(prev[s - 2])
            curr[s] = logsumexp(incoming) + row[token]
        prev = curr
    result = logsumexp(prev[-2:])
    return result if math.isfinite(result) else None
