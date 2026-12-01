# W23 development candidate — local preparation

This replaces repeated model search with reproducible product integration of the fixed W23 hidden-frame adapter. Normal learner feedback remains WhisperKit recognition agreement until human-labeled acoustic calibration and physical acceptance. No model or recording is published by this process.

From a checkout of the V3 branch, on a Mac with Python 3.11 and Node:

```bash
bash v3/research/prepare_w23_local.sh "$HOME/.path-to-polish-w23-$(date +%Y%m%d-%H%M%S)"
```

The command creates a new private directory outside the repository, installs the same pinned dependencies in a dedicated venv, fetches the exact original encoder and public W23 data revisions, fits the fixed adapter, exports normalization and weights, and converts the combined Core ML package. The receipt is written only after numerical conversion parity AND native Swift PCM-to-Core ML parity on all 13 original public reference recordings pass. The local public fixture is tied to the exact adapter digest. Several GB of local downloads and a full model fit/conversion are involved; no paid API or account is required. The inputs/venv can be deleted after preparation. Keep the candidate private pending license review; do not commit, upload, publish or distribute it. Local reconstruction may yield a different adapter SHA-256 across platforms; the package and receipt must agree with each other.

For an explicitly installed DEBUG iPhone build supporting the candidate, place `WhistleW23.mlpackage`, `w23-public-fixtures.json`, `w23-draft-targets.json` and `receipt.json` inside a private local Files folder (not the corpus or adapter training files). First open Home → Acoustic runtime · developer → W23 public reference benchmark, enter the receipt's adapter SHA-256, select the folder and run CPU parity. Then open Compare real practice takes. Enter the adapter SHA-256 from the local receipt, select the folder, and enable the comparison. Return to ordinary Speak practice with consenting personal recordings. Recognition feedback remains unchanged; only runtime and success counts are retained in memory. Disable and clear the session when finished. Do not treat successful inference, synthetic numerical parity or the earlier public counterfactual preference results as pronunciation accuracy.

The GitHub Mac verification job uses the same command in its ephemeral runner directory and deletes all files; only aggregate receipt is emitted. Physical iPhone latency and actual learner/native human-judged accuracy remain separate gates. The FP32 package is a development candidate, not an app distribution size target.

The optional draft-target file is generated from the exact authored source segments and pinned dictionary, tied to the adapter and local receipt digest. In development comparison the latest consenting take can display raw continuous phone/segment margins for every supported draft variant. They are **not scores or correction recommendations**. No native-reviewed mapping or learner accuracy is inferred. Missing/stale targets or unsupported variants abstain. Without the optional target file the comparison remains timings-only. Only the latest draft summary lives in memory; no microphone audio, posterior vectors, history or draft evidence is persisted or exported.
