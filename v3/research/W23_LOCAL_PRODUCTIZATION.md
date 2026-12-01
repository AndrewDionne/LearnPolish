# W23 development candidate — local preparation

This replaces repeated model search with reproducible product integration of the fixed W23 hidden-frame adapter. Normal learner feedback remains WhisperKit recognition agreement until human-labeled acoustic calibration and physical acceptance. No model or recording is published by this process.

From a checkout of the V3 branch, on a Mac with Python 3.11 and Node:

```bash
bash v3/research/prepare_w23_local.sh "$HOME/.path-to-polish-w23-$(date +%Y%m%d-%H%M%S)"
```

The command creates a new private directory outside the repository, installs the same pinned dependencies in a dedicated venv, fetches the exact original encoder and public W23 data revisions, fits the fixed adapter, exports normalization and weights, and converts the combined Core ML package. The receipt is written only after numerical parity passes. Several GB of local downloads and a full model fit/conversion are involved; no paid API or account is required. The inputs/venv can be deleted after preparation. Keep the candidate private pending license review; do not commit, upload, publish or distribute it. Local reconstruction may yield a different adapter SHA-256 across platforms; the package and receipt must agree with each other.

For an explicitly installed DEBUG iPhone build supporting the candidate, place only `WhistleW23.mlpackage` inside a private local Files folder (not the corpus or adapter training files). Open Home → Acoustic runtime · developer → Compare real practice takes. Enter the adapter SHA-256 from the local receipt, select the folder, and enable the comparison. Return to ordinary Speak practice with consenting personal recordings. Recognition feedback remains unchanged; only runtime and success counts are retained in memory. Disable and clear the session when finished. Do not treat successful inference, synthetic numerical parity or the earlier public counterfactual preference results as pronunciation accuracy.

The GitHub Mac verification job uses the same command in its ephemeral runner directory and deletes all files; only aggregate receipt is emitted. Physical iPhone latency and actual learner/native human-judged accuracy remain separate gates. The FP32 package is a development candidate, not an app distribution size target.
