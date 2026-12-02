"""Counterfactual, single-token Polish contrast evidence (research only).

A synthetic *target* mutation is not a synthetic recording or human error label.
Exact upstream model tokens only; no cross-language equivalence substitutions.
"""
from ctc_sequence import sequence_log_probability

GROUPS = (
    ("sibilant_place", ("s", "ʂ", "ɕ")),
    ("voiced_sibilant_place", ("z", "ʐ", "ʑ")),
    ("vowel_y_i", ("ɨ", "i")),
    ("l_w", ("l", "w")),
    ("affricate_place", ("tɕ", "tʂ", "t̪s̪")),
    ("voiced_affricate_place", ("dʑ", "dʐ", "d̪z̪")),
)


def contrast_evidence(log_probs, candidates, vocab, blank):
    if not log_probs or not candidates:
        return []
    # Do not choose one dictionary alternative by acoustic fit and then call
    # another accepted pronunciation an error.
    accepted = {tuple(c) for c in candidates}
    groups = []
    for group, phones in GROUPS:
        usable = {p: vocab[p] for p in phones if p in vocab and vocab[p] != blank}
        if len(usable) >= 2 and len(set(usable.values())) == len(usable):
            groups.append((group, usable))
    result = []
    # Only unambiguous single dictionary sequence for this initial experiment.
    if len(accepted) != 1:
        return result
    expected = next(iter(accepted))
    baseline = sequence_log_probability(log_probs, expected, blank)
    if baseline is None:
        return result
    for group, usable in groups:
        names = {v: p for p, v in usable.items()}
        for position, token in enumerate(expected):
            if token not in names:
                continue
            for alternative, alt_id in usable.items():
                if alt_id == token:
                    continue
                mutated = expected[:position] + (alt_id,) + expected[position+1:]
                if mutated in accepted:
                    continue
                score = sequence_log_probability(log_probs, mutated, blank)
                if score is None:
                    continue
                result.append({"group": group, "token_index": position,
                               "expected_token": names[token], "alternative_token": alternative,
                               "expected_minus_alternative_per_frame": (baseline-score)/len(log_probs)})
                if len(result) >= 24:
                    return result
    return result
