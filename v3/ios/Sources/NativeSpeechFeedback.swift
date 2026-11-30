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
}

