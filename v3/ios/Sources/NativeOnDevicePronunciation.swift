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
    #if DEBUG
    @Published private(set) var timing = NativePronunciationTimingWindow()
    func recordTiming(warmAtStop: Bool, elapsed: TimeInterval,
                      outcome: NativePronunciationTimingWindow.Outcome) {
        timing.record(warmAtStop: warmAtStop, elapsed: elapsed, outcome: outcome)
    }
    func resetTiming() { timing = NativePronunciationTimingWindow() }
    #endif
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

