import SwiftUI

/// A short formative insertion on the ordinary Continue path. The original
/// activity remains the next destination; answering or skipping review does
/// not change its saved source cursor, or require repeating a prior lesson.
struct NativeAdaptiveJourneyScreen: View {
    let afterNodeID: String?
    var onCompletion: (() -> Void)? = nil
    var preparedCards: [NativeFocusedAssessmentCard]? = nil
    var countsAsAdaptiveInsertion = true
    var title = "Journey 1"
    @EnvironmentObject private var learner: LocalLearningStore
    @EnvironmentObject private var navigation: LearningNavigation
    @StateObject private var audio = NativeAudio()
    @State private var speechFeedback: NativeSpeechFeedback?
    @State private var reviewedGeneration: UUID?
    @State private var cards: [NativeFocusedAssessmentCard]?
    @State private var index = 0
    @State private var selected: String?
    @State private var typedAnswer = ""
    @State private var heard = false
    @State private var playbackToken = UUID()
    @State private var reviewCorrect = 0
    @State private var reviewIncorrect = 0
    @State private var reviewRecorded = 0
    @State private var reviewSkipped = 0
    private var expeditionReview: Bool { preparedCards != nil && !countsAsAdaptiveInsertion }

    private var current: NativeFocusedAssessmentCard? {
        guard let cards, cards.indices.contains(index) else { return nil }
        return cards[index]
    }

    private var next: NativeUnifiedJourneyNode? {
        guard let journey = learner.unifiedJourney else { return nil }
        if let afterNodeID, let prior = journey.nodes.first(where: { $0.id == afterNodeID }) {
            return journey.next(after: prior.route)
        }
        return learner.adaptiveJourneyNextNode
    }

    var body: some View {
        VStack(spacing: 16) {
            if let card = current {
                HStack {
                    Label("Practice", systemImage: card.kind.symbol)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(index + 1) / \(cards?.count ?? 0)")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if card.remedialMissID != nil {
                            remedialStudy(card)
                        } else if card.kind.isRecordedSpeech {
                            NativeAdaptiveSpeechCard(card: card, audio: audio, feedback: $speechFeedback,
                                reviewedGeneration: $reviewedGeneration)
                                .id(card.id)
                        } else {
                        Text(card.kind.instruction).font(.headline)
                        if let prompt = card.prompt {
                            Text(prompt).font(.largeTitle.weight(.semibold))
                        }
                        if card.kind == .listening {
                            Button {
                                let token = playbackToken
                                audio.playReference(card.item, rate: 1) { success in
                                    guard token == playbackToken, current?.id == card.id else { return }
                                    if success { heard = true }
                                }
                            } label: {
                                Label("Hear Polish", systemImage: "play.circle.fill")
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        if card.kind == .writtenRecall && selected == nil {
                            NativeWrittenRecallInput(answer: $typedAnswer) { submit(typedAnswer, card: card) }
                        }
                        ForEach(card.options, id: \.self) { option in
                            Button { submit(option, card: card) } label: {
                                HStack {
                                    Text(option).multilineTextAlignment(.leading)
                                    Spacer()
                                    if selected != nil && option == card.correctOption {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                    } else if selected == option {
                                        Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.bordered)
                            .disabled(selected != nil || (card.kind == .listening && !heard))
                        }
                        if let selected {
                            Label(card.answerIsCorrect(selected) ? "Correct" :
                                  card.kind == .writtenRecall ? "Review the taught form" : "We'll practise this again",
                                  systemImage: card.answerIsCorrect(selected) ? "checkmark.circle" : "arrow.clockwise")
                            Text(card.item.polish).font(.title2.weight(.semibold))
                            Text(card.item.english).foregroundStyle(.secondary)
                            if let guide = card.item.pronunciation, !guide.isEmpty {
                                Text(guide).font(.caption).foregroundStyle(.secondary)
                            }
                            if card.kind != .listening, card.item.audio != nil {
                                Button {
                                    audio.playReference(card.item, rate: 1)
                                } label: {
                                    Label("Hear Polish", systemImage: "play.circle")
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        }
                        if let message = audio.message {
                            Text(message).font(.footnote).foregroundStyle(.secondary)
                        }
                        if let error = learner.saveError {
                            Text(error).font(.footnote).foregroundStyle(.red)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical)
                }
                HStack {
                    Spacer()
                    if card.remedialMissID != nil {
                        Button("Skip") { advance() }
                            .buttonStyle(.bordered)
                        Button("Continue") {
                            if learner.confirmAdaptiveRemedialStudy(card) { advance() }
                        }
                        .buttonStyle(.borderedProminent)
                    } else if card.kind.isRecordedSpeech {
                        Button("Skip") { advance() }
                            .disabled(audio.isRecording || audio.isStarting || audio.isPreparingRecording)
                            .buttonStyle(.bordered)
                        Button(audio.usableRecording && reviewedGeneration != audio.takeGeneration ? "Reviewing…" :
                               speechFeedback?.hasScore == true ? "Continue" : "Save without score") {
                            saveSpeech(card)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!audio.usableRecording || reviewedGeneration != audio.takeGeneration)
                    } else {
                        Button(selected == nil ? "Skip" : "Continue") { advance() }
                            .buttonStyle(.borderedProminent)
                    }
                }
            } else if cards == nil {
                ProgressView()
            } else if expeditionReview {
                VStack(alignment:.leading,spacing:12) {
                    Label("Review complete",systemImage:"checkmark.circle")
                        .font(.title2.weight(.semibold))
                    Text("Return to your route whenever you’re ready. These results guide later practice; they do not gate your next destination.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if reviewCorrect + reviewIncorrect > 0 {
                        LabeledContent("Correct answers",value:"\(reviewCorrect)/\(reviewCorrect + reviewIncorrect)")
                    }
                    if reviewRecorded > 0 {
                        LabeledContent("Speech recordings",value:"\(reviewRecorded)")
                        Text("Recorded speech is not an independently validated pronunciation grade.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if reviewSkipped > 0 {
                        LabeledContent("Skipped",value:"\(reviewSkipped)")
                    }
                    if reviewCorrect + reviewIncorrect + reviewRecorded == 0 {
                        Text("No answers or recordings saved in this review.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Return to map") { continueJourney() }
                        .buttonStyle(.borderedProminent)
                        .frame(maxWidth:.infinity)
                }.frame(maxWidth:.infinity,alignment:.leading)
            } else if let next {
                Button("Continue: " + next.title) { continueJourney() }
                    .buttonStyle(.borderedProminent)
            } else {
                ContentUnavailableView("Up to date", systemImage: "checkmark.circle",
                    description: Text("Return to your journey whenever you're ready."))
            }
        }
        .padding(.horizontal)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard cards == nil else { return }
            let planned = preparedCards ?? learner.adaptiveInsertionCards(inline: onCompletion != nil)
            if !planned.isEmpty && (!countsAsAdaptiveInsertion || learner.markAdaptiveInsertionPresented()) {
                cards = planned.map {
                    NativeFocusedAssessmentCard(item: $0.item, kind: $0.kind,
                        options: $0.options.shuffled(), remedialMissID: $0.remedialMissID)
                }
            } else {
                cards = []
                continueJourney()
            }
        }
        .onDisappear {
            playbackToken = UUID()
            audio.discard()
        }
    }

    @ViewBuilder private func remedialStudy(_ card: NativeFocusedAssessmentCard) -> some View {
        Text("Review a familiar word").font(.headline)
        Text(card.item.polish).font(.largeTitle.weight(.semibold))
        Text(card.item.english).font(.title2).foregroundStyle(.secondary)
        if let guide = card.item.pronunciation, !guide.isEmpty {
            Text(guide).font(.caption).foregroundStyle(.secondary)
        }
        if card.item.audio != nil {
            Button { audio.playReference(card.item, rate: 1) } label: {
                Label("Hear Polish", systemImage: "play.circle.fill")
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func submit(_ option: String, card: NativeFocusedAssessmentCard) {
        guard card.remedialMissID == nil, selected == nil, current?.id == card.id, card.acceptsAnswer(option),
              let evidence = card.kind.evidence,
              card.kind != .listening || heard else { return }
        NativePracticeSubmission.commit(store: learner, item: card.item, mode: card.kind.mode,
            understood: card.answerIsCorrect(option), evidence: evidence) {
                selected = option
                typedAnswer = ""
                if expeditionReview {
                    if card.answerIsCorrect(option) { reviewCorrect += 1 }
                    else { reviewIncorrect += 1 }
                }
            }
    }

    private func saveSpeech(_ card: NativeFocusedAssessmentCard) {
        guard current?.id == card.id, card.kind.isRecordedSpeech,
              audio.usableRecording, reviewedGeneration == audio.takeGeneration,
              let evidence = card.kind.evidence else { return }
        NativePracticeSubmission.commit(store: learner, item: card.item, mode: .speak,
            understood: nil, evidence: evidence) {
                if expeditionReview { reviewRecorded += 1 }
                advance(savedSpeech:true)
            }
    }

    private func advance(savedSpeech:Bool = false) {
        if expeditionReview && selected == nil && !savedSpeech {
            reviewSkipped += 1
        }
        speechFeedback = nil
        reviewedGeneration = nil
        playbackToken = UUID()
        audio.discard()
        selected = nil
        typedAnswer = ""
        heard = false
        index += 1
        if current == nil && !expeditionReview { continueJourney() }
    }

    private func continueJourney() {
        if let onCompletion { onCompletion(); return }
        guard let next else { return }
        navigation.openPractice(.adaptiveActivity(nodeID: next.id))
    }
}
