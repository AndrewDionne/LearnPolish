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
                       segments: [Segment],
                       logProbabilityThreshold: Float?,
                       compressionThreshold: Float?,
                       noSpeechThreshold: Float?) -> NativeSpeechFeedback {
        let lexical = segments.filter {
            !NativePronunciationTextAlignment.comparable($0.text).isEmpty
        }
        guard !lexical.isEmpty, lexical.count <= 64 else {
            return .inconclusive("Speech was not recognized clearly. Try another recording.")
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
            recognized: lexical.map(\.text).joined(separator: " "),
            sourceSegments: sourceSegments)
    }
}
