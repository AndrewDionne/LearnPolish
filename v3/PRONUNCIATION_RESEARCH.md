# V3 pronunciation intelligence — research contract (#171)

Owner direction 2026-11-30: keep the current integrated learning UI; prefer on-device scoring with quality and response time equally important. Free-tier services may be used as research comparisons, not learner dependencies. No private recordings, API keys, paid calls, or live service changes in this tranche.

## P03: phonetic target contract

A phoneme is not a character. Store source text, source ID, exact display ranges, explicit pronunciation alternatives, syllable ownership and stress separately; use Unicode grapheme-safe offsets. A phone may cover multiple letters (sz, cz, dź, dzi), and several phones can map to one orthographic grapheme (ą/ę in context). Never turn English-friendly cues into IPA. Do not infer acoustic grade from spelling. Unknown or unreviewed mappings stay ungraded at phone level. Preserve original source text exactly; do not invent syllable boundaries.

Initial **draft research targets** (not approved curriculum pronunciations; not recordings or learner grades):

| Contrast | Candidate lexical targets | Evidence needed |
|---|---|---|
| s / ʂ / ɕ | kasa, kasza, siano | Distinguish sibilant spectra; avoid penalizing accepted contextual variants |
| t͡s / t͡ʂ / t͡ɕ | cena, czeka, cisza | Affricate identity and timing |
| z / ʐ / ʑ | zamek, żaba, ziarno | Voicing and place |
| ɨ / i | być, bić | Vowel identity; account for preceding palatalization |
| final devoicing | chleb, chleby | p vs b in context; spelling is not target |
| nasal realization | kąt, ręka, proszę | Context-dependent nasal consonant or vowel realization; final ę may be oral |
| clusters, stress | dzień dobry, dziękuję, przepraszam | Segment order, completeness and expected stress; no rigid speed target |

Candidate aligner: Polish MFA dictionary/acoustic model (https://huggingface.co/MontrealCorpusTools/polish_mfa and https://mfa-models.readthedocs.io/en/latest/dictionary/Polish/Polish%20MFA%20dictionary%20v2_0_0.html). Desktop alignment only initially; forced alignment can force a wrong utterance into the expected text, so alignment alone is not an accuracy measure. Verify dictionary coverage, license, phone inventory and contextual variants before shipping any derived assets.

## P04 comparative protocol

1. WhisperKit base remains transcript baseline, not a phoneme model.
2. Evaluate multilingual phoneme CTC candidate https://huggingface.co/facebook/wav2vec2-xlsr-53-espeak-cv-ft and tokenizer documentation https://huggingface.co/docs/transformers/model_doc/wav2vec2_phoneme; Polish validation, model license, conversion/quantization and device size not yet demonstrated. Text-only Polish ASR is not an equivalent phoneme model.
3. Compare native acoustic features/DTW (speaker, rate and recording sensitivity) and free-tier provider only if Polish feature support and zero-cost limits verified. No cloud calls by default.
4. Same paired corpus: native Polish speakers, learner attempts, controlled contrast errors and noisy/silent recordings; split by speaker and word, not recording. Native reviewers blind to model output; retain multiple valid variants. No synthetic speech treated as learner ground truth.
5. Measure wrong-sound detection, false-correction rate on native speech, coverage/inconclusive rate, agreement with human judgments, repeatability, warm stop-to-feedback p50/p95, cold model preparation separately, memory and model disk footprint. Proposed engineering targets (not measured or owner-set): warm p50 <= 0.75 s and p95 <= 1.5 s for short words on the physical target iPhone; compare with current WhisperKit. Prefer Pareto improvement; no threshold tuning on held-out test data.
6. A local CTC alignment primitive can test the model-output contract without shipping any model. Alignment is evidence extraction, not scoring. Maintain the recognition-labelled fallback until validated acoustic evidence exists. Never present an invented segment score, or convert silence/low confidence into a zero. Do not delay or block progress on an acoustic grade.

Status: target inventory and evaluation protocol drafted, native reviewer and real acoustic corpus pending. P03 and P04 not certified.