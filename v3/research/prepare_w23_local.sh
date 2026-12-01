#!/usr/bin/env bash
# Local-only development preparation; no model, corpus or audio is uploaded.
set -euo pipefail
umask 077
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
cd "$REPO"
if [[ "$(uname -s)" != Darwin ]]; then
  echo "Combined Core ML preparation requires macOS." >&2; exit 1
fi
if [[ $# != 1 ]]; then
  echo "Usage: bash v3/research/prepare_w23_local.sh /private/new/output-folder" >&2; exit 1
fi
PY="${PTP_W23_PYTHON:-python3.11}"
command -v "$PY" >/dev/null || { echo "Python 3.11 is required (or set PTP_W23_PYTHON)." >&2; exit 1; }
command -v node >/dev/null || { echo "Node.js is required." >&2; exit 1; }
"$PY" -c 'import sys; assert sys.version_info[:2] == (3,11), "Use Python 3.11"'
OUT="$("$PY" - "$1" "$REPO" <<'PYTHON'
from pathlib import Path
import sys
out=Path(sys.argv[1]).expanduser().resolve()
repo=Path(sys.argv[2]).resolve()
if out == repo or repo in out.parents or out.exists():
    raise SystemExit("Choose a new private directory outside the repository")
out.mkdir(parents=True, mode=0o700, exist_ok=False)
print(out)
PYTHON
)"
trap 'echo "Preparation failed. No release or upload was performed. Inspect private output: $OUT" >&2' ERR
mkdir -p "$OUT/inputs/mswc" "$OUT/inputs/whistle" "$OUT/inputs/cat-encoder"
INPUT="$OUT/inputs"
export HF_HUB_DISABLE_TELEMETRY=1 HF_HUB_DISABLE_IMPLICIT_TOKEN=1
"$PY" -m venv "$OUT/venv"
P="$OUT/venv/bin/python"
"$P" -m pip install --disable-pip-version-check 'torch==2.6.0' 'torchaudio==2.6.0' 'transformers==4.51.3' 'numpy<2' 'imageio-ffmpeg==0.6.0' 'coremltools==9.0'
node v2/frontend/scripts/prepare-content.mjs
BASE="https://huggingface.co/datasets/MLCommons/ml_spoken_words/resolve/0bc9df68e92fd6bb54176bf7eb29e2b9e97cb218/data"
curl --fail --location --retry 1 --max-time 90 --max-filesize 50000000 "$BASE/splits/pl/splits.tar.gz" -o "$INPUT/mswc/splits.tar.gz"
curl --fail --location --retry 1 --max-time 300 --max-filesize 1200000000 "$BASE/opus/pl/test/audio/0.tar.gz" -o "$INPUT/mswc/audio-0.tar.gz"
curl --fail --location --retry 1 --max-time 300 --max-filesize 1200000000 "$BASE/opus/pl/dev/audio/0.tar.gz" -o "$INPUT/mswc/dev-0.tar.gz"
for f in config.json best-3.pt; do
  curl --fail --location --retry 1 --max-time 300 "https://huggingface.co/THU-SPMI/whistle-small-polish/resolve/1d423046de603e89d7b16a8bc98f2721510f0f5c/$f" -o "$INPUT/whistle/$f"
done
for f in layer.py encoder.py; do
  curl --fail --location --retry 1 --max-time 60 "https://raw.githubusercontent.com/thu-spmi/CAT/1b77bc21f7a5faac5e47f6bc4445f23ebf0e0633/cat/shared/$f" -o "$INPUT/cat-encoder/$f"
done
curl --fail --location --retry 2 --max-time 120 "https://raw.githubusercontent.com/MontrealCorpusTools/mfa-models/9cbc4c96af41b8a0acbd98eb75888839af9f1e17/dictionary/polish/mfa/polish_mfa.dict" -o "$INPUT/polish.tsv"
echo "dd733a494f686d4902eeea53ddc8660e0059c2962987e3095982911f13a44068  $INPUT/polish.tsv" | shasum -a 256 -c -
export HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1
MANIFEST="v2/frontend/public/generated/lessons.json"
"$P" v3/research/whistle_ctc_adapter_v2.py \
  --model-dir "$INPUT/whistle" --cat-source "$INPUT/cat-encoder" --manifest "$MANIFEST" \
  --dictionary "$INPUT/polish.tsv" --splits "$INPUT/mswc/splits.tar.gz" \
  --archive "$INPUT/mswc/audio-0.tar.gz" --minimal-pairs \
  --contrast-dev-archive "$INPUT/mswc/dev-0.tar.gz" --counterfactual \
  --local-adapter-export "$OUT/w23-adapter-local.json" | tee "$OUT/fit-receipt.jsonl"
test -s "$OUT/w23-adapter-local.json"
"$P" v3/research/whistle_coreml.py \
  --model-dir "$INPUT/whistle" --cat-source "$INPUT/cat-encoder" --manifest "$MANIFEST" \
  --adapter-json "$OUT/w23-adapter-local.json" --output "$OUT/WhistleW23.mlpackage" \
  --native-fixtures "$OUT/w23-public-fixtures.json" \
  | tee "$OUT/conversion-receipt.jsonl"
ADAPTER_DIGEST="$(shasum -a 256 "$OUT/w23-adapter-local.json" | awk '{print $1}')"
swiftc -O -swift-version 5 -D PTP_RESEARCH_CLI -parse-as-library \
  v3/ios/Sources/NativeKaldiFbank.swift \
  v3/ios/Sources/NativePosteriorReference.swift \
  v3/ios/Sources/NativeAcousticEncoder.swift \
  v3/ios/Sources/NativeAcousticParitySuite.swift \
  v3/ios/Sources/NativeW23AcousticEncoder.swift \
  v3/ios/Sources/NativeW23ParitySuite.swift \
  v3/ios/scripts/NativeW23ParityProbe.swift \
  -o "$OUT/native-w23-probe"
"$OUT/native-w23-probe" "$OUT" "$ADAPTER_DIGEST" cpu | tee "$OUT/native-w23-receipt.json"
"$P" - "$OUT" "$(git rev-parse HEAD)" <<'PYTHON'
import hashlib,json,sys
from pathlib import Path
sys.path.insert(0,"v3/research")
from draft_phonetic_targets import generate
from dictionary_coverage import dictionary
out=Path(sys.argv[1])
def receipt(name,status):
    for line in (out/name).read_text().splitlines():
        try: value=json.loads(line)
        except ValueError: continue
        if isinstance(value,dict) and value.get("status")==status: return value
    raise SystemExit("Missing required aggregate receipt: "+status)
fit=receipt("fit-receipt.jsonl","COUNTERFACTUAL_PHONE_PREFERENCE_RESEARCH_ONLY")
converted=receipt("conversion-receipt.jsonl","COREML_W23_ADAPTER_NUMERICAL_PARITY_PASS")
digest=hashlib.sha256((out/"w23-adapter-local.json").read_bytes()).hexdigest()
assert fit["selected_on_validation"]=="hidden_frame" and fit["weights_exported"] is True
assert fit["local_export_receipt"]["sha256"]==converted["adapter_sha256"]==digest
assert fit["local_export_receipt"]["classes"]==converted["classes"]
assert (out/"WhistleW23.mlpackage").is_dir()
native=receipt("native-w23-receipt.json","NATIVE_W23_PUBLIC_PCM_PARITY_PASS")
assert native["adapterSHA256"]==digest and native["classes"]==converted["classes"]
assert native["runtime"]=="macOS" and len(native["rows"])==13 and native["compute"]=="cpu"
raw=(out/"inputs/polish.tsv").read_bytes()
dict_digest=hashlib.sha256(raw).hexdigest()
manifest=json.loads(Path("v2/frontend/public/generated/lessons.json").read_text())
targets,report=generate(manifest,dictionary(raw.decode("utf-8-sig"),upstream_mfa=True))
target_data=json.dumps({"schema":1,"adapter_sha256":digest,"dictionary_sha256":dict_digest,
                        "document":targets},ensure_ascii=False,allow_nan=False,separators=(",",":")).encode()
assert 0<len(target_data)<=4_000_000 and report["native_reviewed"]==0
(out/"w23-draft-targets.json").write_bytes(target_data)
summary={"status":"W23_LOCAL_PRODUCT_CANDIDATE_PREPARED",
         "draft_target_sha256":hashlib.sha256(target_data).hexdigest(),
         "draft_targets":len(targets["targets"]),"native_reviewed_targets":0,"source_commit":sys.argv[2],
         "adapter_sha256":digest,"classes":converted["classes"],
         "package_bytes":converted["package_bytes"],"conversion_probes":len(converted["probes"]),
         "max_abs_delta":max(row["max_abs_delta"] for row in converted["probes"]),
         "native_public_pcm_probes":len(native["rows"]),
         "native_max_abs_delta":max(row["maximumDelta"] for row in native["rows"]),
         "native_warm_median_ms":sorted(row["inferenceMilliseconds"][-1] for row in native["rows"])[6],
         "learner_grade":None,"production_enabled":False}
(out/"receipt.json").write_text(json.dumps(summary,indent=2)+"\n")
print(json.dumps(summary))
PYTHON
echo "Local preparation passed. Copy WhistleW23.mlpackage, w23-public-fixtures.json, w23-draft-targets.json and receipt.json into a private iPhone Files folder for the DEBUG benchmark and comparison."
echo "Adapter SHA-256 and exact candidate receipt: $OUT/receipt.json"
echo "No learner grading, upload or distribution is authorized by this receipt."
