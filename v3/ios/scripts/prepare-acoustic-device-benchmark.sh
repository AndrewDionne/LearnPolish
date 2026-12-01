#!/usr/bin/env bash
# Optional developer-only public reference benchmark, never a learner grader.
# All weights and fixtures are prepared on the owner's Mac, not uploaded.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
[[ "$(uname -s)" == Darwin ]] || { echo "macOS with Xcode tools required." >&2; exit 2; }
[[ "$#" == 1 && "$1" = /* && ! -e "$1" ]] || {
  echo "Usage: bash $0 /absolute/path/to/new-research-folder" >&2; exit 2;
}
DEST="$1"
PARENT="$(dirname "$DEST")"
[[ -d "$PARENT" ]] || { echo "Output parent must already exist." >&2; exit 2; }
for tool in python3.11 node curl swiftc; do
  command -v "$tool" >/dev/null || { echo "Missing $tool" >&2; exit 2; }
done
WORK="$(mktemp -d)"
STAGE="$(mktemp -d "$PARENT/.ptp-acoustic.XXXXXXXX")"
trap 'rm -rf "$WORK" "$STAGE"' EXIT
export HF_HUB_DISABLE_TELEMETRY=1 HF_HUB_DISABLE_IMPLICIT_TOKEN=1
mkdir -p "$WORK/whistle" "$WORK/cat"
for f in config.json best-3.pt; do
  curl --fail --location --retry 1 --max-time 300 --max-filesize 500000000 \
    "https://huggingface.co/THU-SPMI/whistle-small-polish/resolve/1d423046de603e89d7b16a8bc98f2721510f0f5c/$f" -o "$WORK/whistle/$f"
done
echo "dbfbdfa7c15cae04acd9151da7ddee28774c0578a54f4c0cf35989b46e16e2a8  $WORK/whistle/best-3.pt" | shasum -a 256 -c -
for f in layer.py encoder.py; do
  curl --fail --location --retry 1 --max-time 60 \
    "https://raw.githubusercontent.com/thu-spmi/CAT/1b77bc21f7a5faac5e47f6bc4445f23ebf0e0633/cat/shared/$f" -o "$WORK/cat/$f"
done
python3.11 -m venv "$WORK/venv"
PY="$WORK/venv/bin/python"
"$PY" -m pip install --disable-pip-version-check 'torch==2.6.0' 'torchaudio==2.6.0' \
  'transformers==4.51.3' 'numpy<2' 'imageio-ffmpeg==0.6.0' 'coremltools==9.0'
node "$ROOT/v2/frontend/scripts/prepare-content.mjs"
export HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1
"$PY" "$ROOT/v3/research/whistle_coreml.py" --model-dir "$WORK/whistle" \
  --cat-source "$WORK/cat" --manifest "$ROOT/v2/frontend/public/generated/lessons.json" \
  --output "$STAGE/WhistleResearch.mlpackage" --native-fixtures "$STAGE/native-public-fixtures.json" \
  | tee "$STAGE/conversion-receipt.jsonl"
swiftc -O -swift-version 5 -D PTP_RESEARCH_CLI -parse-as-library \
  "$ROOT/v3/ios/Sources/NativeKaldiFbank.swift" \
  "$ROOT/v3/ios/Sources/NativePosteriorReference.swift" \
  "$ROOT/v3/ios/Sources/NativeAcousticEncoder.swift" \
  "$ROOT/v3/ios/Sources/NativeAcousticParitySuite.swift" \
  "$ROOT/v3/ios/scripts/NativeAcousticParityProbe.swift" -o "$WORK/probe"
"$WORK/probe" "$STAGE" cpu | tee "$STAGE/mac-parity-receipt.json"
# Publish only after successful desktop parity. Never replace an existing folder.
[[ ! -e "$DEST" && ! -L "$DEST" ]] || { echo "Destination appeared; refusing overwrite." >&2; exit 1; }
mv "$STAGE" "$DEST"
echo "LOCAL PUBLIC REFERENCE BENCHMARK READY: $DEST"
echo "Copy this folder to Files on the iPhone; open DEBUG Home > Acoustic runtime."
echo "This does not install the model or enable learner grading."
