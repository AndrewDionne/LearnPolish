import Foundation
import SwiftUI
import WhisperKit
import OSLog

/// Device-local multilingual Polish transcription. The model may need a
/// one-time public weights download. Speech stays on the iPhone, and the
/// model is shared between all Speak exercises in this app process.
@MainActor final class NativeOnDevicePronunciation: ObservableObject {
    private let latencyLog = Logger(subsystem: "PathToPolish", category: "PronunciationLatency")
    private let inference = NativeSerialSpeechInference()
    typealias PreparationPhase = NativeSharedModelPreparation<WhisperKit>.Phase
    @Published private(set) var preparationPhase: PreparationPhase = .idle
    private lazy var preparation: NativeSharedModelPreparation<WhisperKit> = {
        let loader = NativeSharedModelPreparation<WhisperKit> {
            // Never use an English-only model for original Polish speech.
            try await WhisperKit(WhisperKitConfig(model: "base", verbose: false))
        }
        loader.onPhaseChange = { [weak self] phase in self?.preparationPhase = phase }
        return loader
    }()

    /// Start public weight preparation while the learner records, rather
    /// than waiting for Stop. No account or audio leaves the device.
    func prewarmForPractice() {
        preparation.prewarm()
    }

    private func readyModel() async throws -> WhisperKit {
        do { return try await preparation.ready() }
        catch { throw NativeOnDeviceSpeechError.modelSetup }
    }

    func assess(item: LessonItem, recording: URL) async throws -> NativeSpeechFeedback {
        guard item.referenceReview != "practice_only", !item.polish.isEmpty,
              FileManager.default.fileExists(atPath: recording.path) else {
            throw NativeOnDeviceSpeechError.unavailable
        }
        let began = ProcessInfo.processInfo.systemUptime
        let modelWasReady = preparationPhase == .ready
        let engine = try await readyModel()
        let modelReady = ProcessInfo.processInfo.systemUptime
        try Task.checkCancellation()
        let options = DecodingOptions(language: "pl", temperatureFallbackCount: 0,
                                      detectLanguage: false)
        let result = try await inference.run {
            // The take may have been discarded while waiting for an earlier
            // operation to actually finish. Do not decode a missing file.
            guard FileManager.default.fileExists(atPath: recording.path) else {
                throw NativeOnDeviceSpeechError.unavailable
            }
            return try await engine.transcribe(audioPath: recording.path,
                                               decodeOptions: options)
        }
        try Task.checkCancellation()
        let decoded = ProcessInfo.processInfo.systemUptime
        let feedback = NativePronunciationTextAlignment.assess(
            reference: item.polish,
            recognized: result.map(\.text).joined(separator: " "),
            sourceSegments: item.pronunciationSegments?.segments
        )
        let finished = ProcessInfo.processInfo.systemUptime
        // Timing only: no audio, transcript, lesson identity or user metadata.
        let setupMS = Int((modelReady - began) * 1000)
        let decodeMS = Int((decoded - modelReady) * 1000)
        let alignmentMS = Int((finished - decoded) * 1000)
        let totalMS = Int((finished - began) * 1000)
        latencyLog.info("warm=\(modelWasReady, privacy: .public) setup_ms=\(setupMS, privacy: .public) decode_ms=\(decodeMS, privacy: .public) alignment_ms=\(alignmentMS, privacy: .public) total_ms=\(totalMS, privacy: .public)")
        return feedback
    }
}

enum NativeOnDeviceSpeechError: LocalizedError {
    case modelSetup, unavailable

    var errorDescription: String? {
        switch self {
        case .modelSetup:
            return "The Polish speech model could not be prepared. Connect to Wi-Fi once to install the on-device model, then try again. Recording still works."
        case .unavailable:
            return "This recording cannot be reviewed. Record another take."
        }
    }
}

/// A transcript-match estimate, NOT calibrated acoustic phoneme or syllable
/// grading. Only the actual output of local Polish speech recognition is
/// compared with the original source text. No response => no numeric score.
enum NativePronunciationTextAlignment {
    private static let polishLocale = Locale(identifier: "pl_PL")

    static func comparable(_ value: String) -> [Character] {
        let normalized = value.precomposedStringWithCanonicalMapping
            .lowercased(with: polishLocale)
        return normalized.filter { $0.isLetter || $0.isNumber }.map { $0 }
    }

    static func assess(reference: String, recognized: String,
                       sourceSegments: [String]?) -> NativeSpeechFeedback {
        let segments: [String]
        if let sourceSegments, !sourceSegments.isEmpty,
           sourceSegments.joined() == reference, sourceSegments.count <= 32 {
            segments = sourceSegments
        } else {
            // Original words only when there are no authored boundaries:
            // never manufacture phoneme/syllable boundaries to show a score.
            segments = splitWordsPreservingWhitespace(reference)
        }
        let expected = comparable(reference), heard = comparable(recognized)
        guard !expected.isEmpty, !heard.isEmpty else {
            return .inconclusive("Speech was not recognized clearly. Try another recording.")
        }
        guard expected.count <= 400, heard.count <= 400 else {
            return .inconclusive("This recording could not be matched reliably. Try again.")
        }
        var owners: [Int] = []
        for (index, segment) in segments.enumerated() {
            owners.append(contentsOf: Array(repeating: index, count: comparable(segment).count))
        }
        guard owners.count == expected.count else {
            return .inconclusive("The original Polish text could not be aligned.")
        }

        let rows = expected.count + 1, columns = heard.count + 1
        var distance = Array(repeating: Array(repeating: 0, count: columns), count: rows)
        for i in 0..<rows { distance[i][0] = i }
        for j in 0..<columns { distance[0][j] = j }
        for i in 1..<rows {
            for j in 1..<columns {
                let cost = expected[i-1] == heard[j-1] ? 0 : 1
                distance[i][j] = min(distance[i-1][j-1] + cost,
                                     distance[i-1][j] + 1,
                                     distance[i][j-1] + 1)
            }
        }

        var correct = Array(repeating: 0, count: segments.count)
        var errors = Array(repeating: 0, count: segments.count)
        var i = expected.count, j = heard.count
        while i > 0 || j > 0 {
            if i > 0 && j > 0 {
                let cost = expected[i-1] == heard[j-1] ? 0 : 1
                if distance[i][j] == distance[i-1][j-1] + cost {
                    if cost == 0 { correct[owners[i-1]] += 1 }
                    else { errors[owners[i-1]] += 1 }
                    i -= 1
                    j -= 1
                    continue
                }
            }
            if i > 0 && distance[i][j] == distance[i-1][j] + 1 {
                errors[owners[i-1]] += 1
                i -= 1
            } else if j > 0 {
                let nearest = owners[min(max(i - 1, 0), owners.count - 1)]
                errors[nearest] += 1
                j -= 1
            }
        }

        let difference = distance[expected.count][heard.count]
        let maximumLength = Double(Swift.max(expected.count, heard.count))
        let errorRatio = Double(difference) / maximumLength
        let similarity = Swift.max(0.0, 1.0 - errorRatio)
        let score = Int((similarity * 100.0).rounded())
        let parts: [NativeColourPart] = segments.enumerated().map { index, text in
            let weight = correct[index] + errors[index]
            let hint: NativeColourPart.Hint
            if weight == 0 {
                hint = .uncertain
            } else {
                let fraction = Double(correct[index]) / Double(weight)
                hint = fraction >= 0.85 ? .close : fraction >= 0.5 ? .review : .focus
            }
            return NativeColourPart(polish: text, hint: hint)
        }
        return .onDeviceRecognition(score: score, parts: parts)
    }

    private static func splitWordsPreservingWhitespace(_ text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var previousWasSpace: Bool?
        for char in text {
            let isSpace = char.isWhitespace
            if let previousWasSpace, previousWasSpace != isSpace {
                parts.append(current)
                current = ""
            }
            current.append(char)
            previousWasSpace = isSpace
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }
}
