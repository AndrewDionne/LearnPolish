#!/usr/bin/env bash
# Compile and run the actual Foundation-only native sources and their existing
# XCTest suites without downloading models or requiring Xcode. Temporary
# package only; never edit generated resources, user checkout, or app data.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
command -v swift >/dev/null || { echo "Swift 5.9+ required" >&2; exit 2; }
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/Sources/PathToPolish" "$WORK/Tests/PathToPolishTests"
sources=(
  AudioFiles LearningModels NativeCTCEvidence NativeKaldiFbank
  NativeAcousticTarget NativeResearchAcousticProjection NativeResearchFocusPlanner
  NativePosteriorReference NativeSharedModelPreparation NativeSerialSpeechInference
  NativeSpeechFeedback NativePronunciationTextAlignment NativePronunciationPresentation
  NativePronunciationTimingWindow NativeRecognitionReliability
)
tests=(
  NativeCTCEvidenceTests NativeKaldiFbankTests NativeAcousticTargetTests
  NativeResearchAcousticProjectionTests NativePosteriorReferenceTests
  NativeSharedModelPreparationTests NativeSerialSpeechInferenceTests
  NativeOnDevicePronunciationTests NativePronunciationPresentationTests
  NativePronunciationTimingWindowTests NativeRecognitionReliabilityTests
)
for f in "${sources[@]}"; do
  cp "$ROOT/v3/ios/Sources/$f.swift" "$WORK/Sources/PathToPolish/"
done
for f in "${tests[@]}"; do
  cp "$ROOT/v3/ios/Tests/$f.swift" "$WORK/Tests/PathToPolishTests/"
done
cat > "$WORK/Package.swift" <<'SWIFT'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "PathToPolishPortableTests",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "PathToPolish"),
        .testTarget(name: "PathToPolishTests", dependencies: ["PathToPolish"])
    ]
)
SWIFT
swift --version
echo "Portable native source witness: $(git -C "$ROOT" rev-parse HEAD)"
swift test --package-path "$WORK" --jobs 2
echo "PTP PORTABLE NATIVE TESTS PASS — not iOS/Core ML/AVFoundation certification"
