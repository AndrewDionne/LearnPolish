# W23 development candidate — local preparation

This replaces repeated model search with reproducible product integration of the fixed W23 hidden-frame adapter. Normal learner feedback remains WhisperKit recognition agreement until human-labeled acoustic calibration and physical acceptance. No model or recording is published by this process.

From a checkout of the V3 branch, on a Mac with Python 3.11 and Node:

```bash
bash v3/research/prepare_w23_local.sh "$HOME/.path-to-polish-w23-$(date +%Y%m%d-%H%M%S)"
```

The command creates a new private directory outside the repository, installs the same pinned dependencies in a dedicated venv, fetches the exact original encoder and public W23 data revisions, fits the fixed adapter, exports normalization and weights, and converts the combined Core ML package. The receipt is written only after numerical conversion parity AND native Swift PCM-to-Core ML parity on all 13 original public reference recordings pass. The local public fixture is tied to the exact adapter digest. Several GB of local downloads and a full model fit/conversion are involved; no paid API or account is required. The inputs/venv can be deleted after preparation. Keep the candidate private pending license review; do not commit, upload, publish or distribute it. Local reconstruction may yield a different adapter SHA-256 across platforms; the package and receipt must agree with each other.

For an explicitly installed DEBUG iPhone build supporting the candidate, stage the verified local candidate into one private transfer zip (no new model fit):

```bash
python3 v3/research/stage_w23_phone.py "$CANDIDATE" "$HOME/Downloads/PTP-W23-private.zip"
```

AirDrop the zip to your own iPhone, unpack in Files, and select the extracted folder in Home → Acoustic runtime · developer → W23 public reference benchmark. Run CPU parity, optionally All available units, then open Compare real practice takes and choose the same folder. Both screens read its matching preparation receipt automatically. No digest typing. The zip contains only the four allowlisted development files/package, never training data, venv, adapter training JSON, or private recordings. Do not share or distribute this zip. Return to ordinary Speak practice with consenting personal recordings. Recognition feedback remains unchanged; only runtime, success counts and optional latest uncalibrated draft evidence are retained in memory. Disable and clear the session when finished. Do not treat successful inference, synthetic numerical parity or the earlier public counterfactual preference results as pronunciation accuracy.

The GitHub Mac verification job uses the same command in its ephemeral runner directory and deletes all files; only aggregate receipt is emitted. Physical iPhone latency and actual learner/native human-judged accuracy remain separate gates. The FP32 package is a development candidate, not an app distribution size target.

The optional draft-target file is generated from the exact authored source segments and pinned dictionary, tied to the adapter and local receipt digest. In development comparison the latest consenting take can display raw continuous phone/segment margins for every supported draft variant. They are **not scores or correction recommendations**. No native-reviewed mapping or learner accuracy is inferred. Missing/stale targets or unsupported variants abstain. Without the optional target file the comparison remains timings-only. Only the latest draft summary lives in memory; no microphone audio, posterior vectors, history or draft evidence is persisted or exported.

## Private human-label calibration

No automatic calibration dataset is assumed to exist. An independent native reviewer must first review the source targets and label actual consented/appropriately licensed recordings without seeing model results. Use the existing source-target schema with `native_reviewed` and a genuine nonpersonal review receipt, not the generated draft-target wrapper. Independently designate development and held-out splits by **both speaker and constituent lexical word** before evaluating the model.

The private corpus JSON is schema 1 with `sampling_protocol` ("case_control" for a controlled error sample; "representative_learner_cohort" only for genuinely representative sampling) and `takes`. Each take has pseudonymous `take_id`, `speaker_id`, `source_id`, `split`, `review_status: "blind_adjudicated"`, `provenance: "explicitly_consented"` or `"licensed_public"`, relative `wav` filename, zero-based human-selected `variant_index`, and `labels`: one correct/error/uncertain label for every phone occurrence in that reviewed variant. These are actual human judgments, never synthetic labels or labels inferred from WhisperKit. Use mono 16 kHz PCM16 WAV. Unusable recordings count as abstentions; uncertain human labels are reported separately. Do not copy private recordings or annotation files into GitHub.

Using the candidate's existing private Python environment:

```bash
"$CANDIDATE/venv/bin/python" v3/research/w23_calibration.py \
  --package "$CANDIDATE/WhistleW23.mlpackage" \
  --adapter-sha256 "$ADAPTER_SHA256" \
  --manifest v2/frontend/public/generated/lessons.json \
  --reviewed-targets "$PRIVATE/reviewed-targets.json" \
  --corpus "$PRIVATE/corpus.json" --audio-folder "$PRIVATE/audio" \
  --output "$PRIVATE/w23-calibration-report.json"
```

This runs the actual combined Core ML package locally on macOS, with the same bounded PCM quality gates and raw filterbank contract. Fits are separate per exact phone, use development rows only and assess held-out coverage, false focus, error detection and calibration; insufficient support returns no fit. Adapter identity remains distinct from the original encoder tokenizer. No phone-level profile or resulting percentages are automatically enabled in the learner app. Physical native parity, representative human validation, acceptable variant review and explicit release approval remain necessary.
