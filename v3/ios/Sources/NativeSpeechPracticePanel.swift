import SwiftUI
import OSLog

/// Pronunciation review is a core part of both native Speak flows. A finished
/// microphone take is automatically evaluated on the iPhone, with no account,
/// private service, provider permissions or cloud audio upload.
struct NativeSpeechPracticePanel: View {
    let item: LessonItem
    @ObservedObject var audio: NativeAudio
    @Binding var feedback: NativeSpeechFeedback?
    // Optional focused-test observer; ordinary learning is unchanged.
    var onReviewPhase: ((UUID, Bool) -> Void)? = nil
    // Focused tests reveal the answer only after the first usable take.
    // They do not overwrite that take after its answer is visible.
    var allowsRetake = true
    @EnvironmentObject private var reviewer: NativeOnDevicePronunciation

    private let latencyLog = Logger(subsystem: "PathToPolish", category: "PronunciationLatency")
    @State private var busy = false
    @State private var attemptedGeneration: UUID?
    @State private var message: String?
    @State private var request: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if audio.hasRecording && !audio.isRecording {
                if item.referenceReview == "practice_only" && audio.usableRecording {
                    Text("Practice recording only; no recognition score for this reference.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if busy {
                    ProgressView("Reviewing your Polish pronunciation…")
                    if reviewer.preparationPhase != .ready {
                        Text("Preparing the on-device Polish model. The first preparation may need a public model download.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                    Button("Try pronunciation review again") { reviewRecording(allowRetry: true) }
                        .buttonStyle(.bordered)
                        .disabled(!audio.usableRecording)
                } else if let feedback {
                    switch feedback {
                    case .onDeviceRecognition:
                        Text("Colours reflect recognized text, not calibrated sound accuracy.")
                            .font(.caption).foregroundStyle(.secondary)
                    case .inconclusive(let reason):
                        Text(allowsRetake ? reason :
                            "No reliable recognition result. Save the ungraded attempt or skip.")
                            .font(.footnote).foregroundStyle(.secondary)
                    case .blend:
                        EmptyView()
                    }
                }
            }
        }
        .onAppear {
            if audio.usableRecording { reviewRecording() }
        }
        .onChange(of: audio.usableRecording) { _, ready in
            if ready { reviewRecording() }
        }
        .onChange(of: audio.takeGeneration) { _, _ in
            clear()
            if audio.usableRecording { reviewRecording() }
        }
        .onDisappear { clear() }
    }

    private func reviewRecording(allowRetry: Bool = false) {
        guard item.referenceReview != "practice_only", !busy, audio.usableRecording,
              let take = audio.preparedRecognitionTake else { return }
        let generation = audio.takeGeneration
        guard attemptedGeneration != generation || allowRetry else { return }
        let firstAttempt = attemptedGeneration != generation && !allowRetry
        let stoppedAt = audio.recordingStopUptime
        let warmAtStop = audio.modelWarmAtStop
        attemptedGeneration = generation
        busy = true
        feedback = nil
        message = nil
        onReviewPhase?(generation, false)
        request = Task { @MainActor in
            do {
                let result = try await reviewer.assess(item: item, take: take)
                guard !Task.isCancelled, audio.takeGeneration == generation else { return }
                feedback = result
                // Measure the first feedback publication, not manual retries.
                // No identifiers, scores, transcripts, or recordings are logged.
                if firstAttempt, let stoppedAt {
                    let duration = max(0, ProcessInfo.processInfo.systemUptime - stoppedAt)
                    let elapsed = Int(duration * 1000)
                    let scored: Bool
                    switch result {
                    case .onDeviceRecognition, .blend: scored = true
                    case .inconclusive: scored = false
                    }
                    latencyLog.info("stop_to_feedback_ms=\(elapsed, privacy: .public) scored=\(scored, privacy: .public)")
                    #if DEBUG
                    if let warmAtStop {
                        reviewer.recordTiming(warmAtStop: warmAtStop, elapsed: duration,
                                              outcome: scored ? .scored : .inconclusive)
                    }
                    #endif
                }
            } catch {
                guard !Task.isCancelled, audio.takeGeneration == generation else { return }
                #if DEBUG
                if firstAttempt, let stoppedAt, let warmAtStop {
                    reviewer.recordTiming(warmAtStop: warmAtStop,
                        elapsed: ProcessInfo.processInfo.systemUptime - stoppedAt, outcome: .failed)
                }
                #endif
                message = (error as? LocalizedError)?.errorDescription ??
                    "Polish recognition was unavailable for this take."
            }
            if audio.takeGeneration == generation {
                busy = false
                request = nil
                onReviewPhase?(generation, true)
                #if DEBUG
                // Run the explicit development comparison only AFTER normal
                // feedback has been published, never on a manual retry.
                if firstAttempt, !Task.isCancelled {
                    reviewer.w23Shadow.submit(take: take,item:item,stoppedAt:stoppedAt)
                }
                #endif
            }
        }
    }

    private func clear() {
        request?.cancel()
        request = nil
        busy = false
        attemptedGeneration = nil
        feedback = nil
        message = nil
    }
}
