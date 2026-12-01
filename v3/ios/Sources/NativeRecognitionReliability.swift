import Foundation

/// A recognition reliability gate, NOT a pronunciation assessment.
/// The thresholds are passed from the exact decoding configuration used
/// by the pinned WhisperKit model. Unreliable recognition is inconclusive,
/// not a zero grade or a red syllable.
enum NativeRecognitionReliability {
    struct Segment {
        let text: String
        let averageLogProbability: Float
        let compressionRatio: Float
        let noSpeechProbability: Float
    }

    static func assess(reference: String, sourceSegments: [String]?,
                       recognized: String, segments: [Segment],
                       logProbabilityThreshold: Float?,
                       compressionThreshold: Float?,
                       noSpeechThreshold: Float?) -> NativeSpeechFeedback {
        // Use the canonical full utterance as the scoring input, exactly
        // as the original recognition path did. Segments supply confidence,
        // never an alternative transcript selected for a better score.
        // Fail closed on serialized Whisper control-token leakage rather
        // than stripping arbitrary text or treating metadata as phonemes.
        let hasControlMarker: (String) -> Bool = {
            $0.contains("<|") || $0.contains("|>")
        }
        guard !hasControlMarker(recognized),
              !segments.contains(where: { hasControlMarker($0.text) }) else {
            return .inconclusive("Recognition returned internal formatting. Try another recording.")
        }
        let lexical = segments.filter {
            !NativePronunciationTextAlignment.comparable($0.text).isEmpty
        }
        guard !lexical.isEmpty, lexical.count <= 64 else {
            return .inconclusive("Speech was not recognized clearly. Try another recording.")
        }
        let joined = lexical.map(\.text).joined(separator: " ")
        guard NativePronunciationTextAlignment.comparable(recognized) ==
                NativePronunciationTextAlignment.comparable(joined) else {
            return .inconclusive("Recognition results did not agree. Try another recording.")
        }
        // Do not cherry-pick high-confidence segments out of an utterance:
        // that would hide omissions or insertions and inflate agreement.
        for segment in lexical {
            let logProbability = segment.averageLogProbability
            let compression = segment.compressionRatio
            let silence = segment.noSpeechProbability
            guard logProbability.isFinite, logProbability <= 0,
                  compression.isFinite, compression >= 0,
                  silence.isFinite, (0...1).contains(silence) else {
                return .inconclusive("This recording could not be reviewed reliably. Try another recording.")
            }
            if let threshold = noSpeechThreshold, silence > threshold {
                return .inconclusive("Speech was not recognized clearly. Try another recording.")
            }
            if let threshold = logProbabilityThreshold, logProbability < threshold {
                return .inconclusive("Recognition was uncertain. Listen to the reference and try again.")
            }
            if let threshold = compressionThreshold, compression > threshold {
                return .inconclusive("Recognition was uncertain. Listen to the reference and try again.")
            }
        }
        return NativePronunciationTextAlignment.assess(reference: reference,
            recognized: recognized,
            sourceSegments: sourceSegments)
    }
}
