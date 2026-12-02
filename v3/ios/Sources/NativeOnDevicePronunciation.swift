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
    let w23Shadow = NativeW23ShadowController()
    func recordTiming(warmAtStop: Bool, elapsed: TimeInterval,
                      outcome: NativePronunciationTimingWindow.Outcome) {
        timing.record(warmAtStop: warmAtStop, elapsed: elapsed, outcome: outcome)
    }
    func resetTiming() { timing = NativePronunciationTimingWindow() }
    #endif
    private lazy var preparation: NativeSharedModelPreparation<WhisperKit> = {
        let loader = NativeSharedModelPreparation<WhisperKit> {
            // The pinned v1.0.0 initializer defaults to load=false when
            // modelFolder is not explicitly provided. A downloaded model
            // is not yet a ready recognizer: load the Core ML models here,
            // during the first explicit Record action, not after Stop.
            let model = try await WhisperKit(WhisperKitConfig(
                model: "base", verbose: false, load: true))
            guard model.modelState == .loaded else {
                throw NativeOnDeviceSpeechError.modelSetup
            }
            return model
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

    func assess(item: LessonItem, take: NativePreparedPronunciationTake) async throws -> NativeSpeechFeedback {
        guard item.referenceReview != "practice_only", !item.polish.isEmpty else {
            throw NativeOnDeviceSpeechError.unavailable
        }
        let began = ProcessInfo.processInfo.systemUptime
        let modelWasReady = preparationPhase == .ready
        let engine = try await readyModel()
        let modelReady = ProcessInfo.processInfo.systemUptime
        try Task.checkCancellation()
        let options = DecodingOptions(language: "pl", temperatureFallbackCount: 0,
                                      detectLanguage: false, skipSpecialTokens: true)
        let result = try await inference.run {
            // The same prepared float array already passed the take quality
            // check. Cancellation of a superseded generation is checked by
            // the gate; no second file read, resampling, or quantization.
            return try await engine.transcribe(audioArray: take.recognitionSamples,
                                               decodeOptions: options)
        }
        try Task.checkCancellation()
        let decoded = ProcessInfo.processInfo.systemUptime
        let feedback = NativeRecognitionReliability.assess(
            reference: item.polish,
            sourceSegments: item.pronunciationSegments?.segments,
            // v1.0.0 TranscribeTask always removes nonlexical token IDs
            // from result.text. SegmentSeeker only does so when
            // skipSpecialTokens is enabled. Never grade decoder metadata.
            recognized: result.map(\.text).joined(separator: " "),
            segments: result.flatMap(\.segments).map {
                .init(text: $0.text, averageLogProbability: $0.avgLogprob,
                      compressionRatio: $0.compressionRatio, noSpeechProbability: $0.noSpeechProb)
            },
            logProbabilityThreshold: options.logProbThreshold,
            compressionThreshold: options.compressionRatioThreshold,
            noSpeechThreshold: options.noSpeechThreshold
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

