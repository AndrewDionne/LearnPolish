import Foundation

struct NativeColourPart: Equatable {
    enum Hint: String, Decodable { case close, review, focus, uncertain }
    let polish: String
    let hint: Hint
}
enum NativeSpeechFeedback: Equatable {
    case blend(score: Int, parts: [NativeColourPart]) // Retain legacy decoder parity.
    case onDeviceRecognition(score: Int, parts: [NativeColourPart])
    case inconclusive(String)

    var hasScore: Bool {
        switch self {
        case .blend, .onDeviceRecognition: return true
        case .inconclusive: return false
        }
    }
}

/// The learner can continue offline or after an unavailable review, but a
/// missing result must never look like a completed scored review.
enum NativeSpeakCompletion {
    static func title(feedback: NativeSpeechFeedback?, practiceOnly: Bool) -> String {
        if practiceOnly { return "Continue" }
        return feedback?.hasScore == true ? "Continue" : "Continue without score"
    }
}

