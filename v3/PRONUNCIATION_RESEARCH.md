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

## PTP-A reproducible research workflow (2026-11-30)

Run from repository root on a local development machine. Keep all input dictionaries, model files, corpora and detailed JSON output outside the repository. No raw recordings or identifying metadata belong in GitHub. The commands below are local-only; model/dictionary acquisition is a separate explicit action subject to license checks.

```sh
python3 -m unittest discover -s v3/research -p 'test_*.py' -v
node v2/frontend/scripts/prepare-content.mjs
python3 v3/research/dictionary_coverage.py --manifest v2/frontend/public/generated/lessons.json --dictionary "$PRIVATE_DIR/polish.tsv" --dictionary-id "$DICTIONARY_VERSION_LICENSE" --output "$PRIVATE_DIR/coverage.json"
python3 v3/research/phonetic_targets.py --manifest v2/frontend/public/generated/lessons.json --targets "$PRIVATE_DIR/targets.json"
python3 v3/research/phoneme_probe.py --model-dir "$PRIVATE_DIR/model" --wav "$PRIVATE_DIR/sample.wav" --phone "$REVIEWED_PHONE_1" --phone "$REVIEWED_PHONE_2" --repeat 5
python3 v3/research/paired_benchmark.py --records "$PRIVATE_DIR/paired.json"
```

- Dictionary input is unweighted UTF-8 word-TAB-space-separated-phones; explicitly normalize a weighted upstream dictionary before use, preserving license/provenance. The coverage report is an inventory, not an approved phonetic target. Missing/unsupported words stay unmapped.
- Target file schema: `schema_version: 1`, `status: research_only`, `targets` array. Each entry has `source_id`, exact `polish`, original `segments`, `review_status` (draft/native_reviewed), nonpersonal `review_receipt` for reviewed entries, and `variants` (ordered `phones` entries with `token` and zero-based contiguous `segments` indices, optional `stressed_segments`). Validation does not authenticate a review receipt; independent linguistic review is necessary.
- Paired records: private array of `take_id`, `speaker_id`, `lexical_target`, `split` (development/held_out), `sample_class` (native/learner/contrast_error/noise_or_silence), `provenance` (licensed_public/explicitly_consented), and `probes` mapping each engine name to probe JSON or null. Both split partitions must be disjoint by speaker and constituent lexical word. Aggregate output excludes the private identities. Only compare timing on the same hardware and recording cohort; first-run alignment availability is not correctness. Warm summaries use one median per take, then nearest-rank p50/p95 across takes; physical stop-to-feedback is a separate metric.
- Native engine timing logs contain only numeric duration fields and warm/cold status; collect physical iPhone timing separately from desktop inference. No synthetic score is learner-facing.

PTP-A cumulative CI includes dependency-free research regressions and the existing native build/XCTest suite. A passing synthetic suite does not establish dictionary coverage, real model capability, human agreement, or physical latency. No acoustic model is shipped by these tools.
