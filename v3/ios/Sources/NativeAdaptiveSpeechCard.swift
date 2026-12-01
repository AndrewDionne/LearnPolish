import SwiftUI

/// Closed-book speaking uses the existing recording and coloured recognition
/// experience. No answer-bearing material is displayed until a usable take.
struct NativeAdaptiveSpeechCard: View {
    let card: NativeFocusedAssessmentCard
    @ObservedObject var audio: NativeAudio
    @Binding var feedback: NativeSpeechFeedback?
    @Binding var reviewedGeneration: UUID?
    @EnvironmentObject private var reviewer: NativeOnDevicePronunciation

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(card.kind.instruction).font(.headline)
            if card.kind == .spokenRecall && !audio.usableRecording {
                Text(card.item.english).font(.largeTitle.weight(.semibold))
            } else {
                NativeSpeechWord(polish: card.item.polish, feedback: feedback,
                    meaning: audio.usableRecording ? card.item.english : nil)
                    .font(.largeTitle.weight(.semibold))
            }
            if audio.isRecording {
                Button { audio.stopRecording() } label: {
                    Label("Stop", systemImage: "stop.fill")
                }.buttonStyle(.borderedProminent).tint(.red)
            } else if !audio.usableRecording {
                Button {
                    audio.requestPronunciationRecord(reviewer: reviewer,
                        eligible: card.item.referenceReview != "practice_only")
                } label: {
                    Label(audio.hasRecording ? "Record again" : "Record", systemImage: "mic")
                }
                .buttonStyle(.borderedProminent)
                .disabled(audio.isStarting || audio.isPreparingRecording)
            }
            if audio.isStarting || audio.isPreparingRecording {
                ProgressView(audio.isStarting ? "Preparing microphone…" : "Checking recording…")
            }
            if audio.hasRecording && !audio.isRecording {
                NativeSpeechPracticePanel(item: card.item, audio: audio, feedback: $feedback,
                    onReviewPhase: { generation, finished in
                        guard audio.takeGeneration == generation else { return }
                        reviewedGeneration = finished ? generation : nil
                    }, allowsRetake: false).id(card.id)
            }
            if audio.usableRecording {
                HStack {
                    Button { audio.playReference(card.item, rate: 1) } label: {
                        Label("Hear Polish", systemImage: "play.circle")
                    }
                    Button { audio.playRecording() } label: {
                        Label("Replay", systemImage: "play.fill")
                    }
                }.buttonStyle(.bordered)
            }
        }
    }
}
