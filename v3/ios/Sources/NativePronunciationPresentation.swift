import Foundation

/// Shows genuine source-bound feedback. An on-device /100 number estimates
/// speech-to-text agreement, never calibrated acoustic syllable performance.
struct NativePronunciationPresentation {
    let score: Int
    let segments: [NativeColourPart]
    let onDevice: Bool

    init?(polish: String, feedback: NativeSpeechFeedback?) {
        let score: Int
        let segments: [NativeColourPart]
        let local: Bool
        guard let feedback else { return nil }
        switch feedback {
        case .blend(let value, let parts):
            score = value; segments = parts; local = false
        case .onDeviceRecognition(let value, let parts):
            score = value; segments = parts; local = true
        default:
            return nil
        }
        guard (0...100).contains(score), !segments.isEmpty,
              segments.allSatisfy({ !$0.polish.isEmpty }),
              segments.map(\.polish).joined().utf8.elementsEqual(polish.utf8) else { return nil }
        self.score = score
        self.segments = segments
        self.onDevice = local
    }
}

