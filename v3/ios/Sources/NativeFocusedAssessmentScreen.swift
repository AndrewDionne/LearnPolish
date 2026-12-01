import SwiftUI

struct NativeFocusedAssessmentMenu: View {
    @EnvironmentObject private var learner: LocalLearningStore

    var body: some View {
        List {
            Section {
                Text("Test material you have already practised. Choose one skill.")
                    .foregroundStyle(.secondary)
            }
            ForEach(NativeFocusedAssessmentKind.allCases) { kind in
                let cards = NativeFocusedAssessmentQueue.snapshot(
                    kind: kind, lessons: learner.lessons, records: learner.profile.records,
                    events: learner.profile.practiceJournal?.events ?? [],
                    explicitIntroductions: learner.openBookIntroducedIDs)
                if cards.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(kind.title, systemImage: kind.symbol)
                        Text("Practise more vocabulary to unlock this test.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.secondary)
                } else {
                    NavigationLink {
                        NativeFocusedAssessmentSession(kind: kind, cards: cards)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Label(kind.title, systemImage: kind.symbol).font(.headline)
                            Text("\(cards.count) familiar items")
                                .font(.caption).foregroundStyle(.secondary)
                            if let history = NativeFocusedAssessmentSummary.results(kind: kind,
                                events: learner.profile.practiceJournal?.events ?? []) {
                                Text(kind.isRecordedSpeech
                                     ? "Previous tests: \(history.answered) recorded attempts"
                                     : "Previous tests: \(history.correct)/\(history.answered) correct")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Focused tests")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct NativeFocusedAssessmentSession: View {
    let kind: NativeFocusedAssessmentKind
    @State private var cards: [NativeFocusedAssessmentCard]
    @State private var index = 0
    @State private var selected: String?
    @State private var typedAnswer = ""
    @State private var playedReference = false
    @State private var feedback: NativeSpeechFeedback?
    @State private var reviewedGeneration: UUID?
    @State private var answered = 0
    @State private var correct = 0
    @State private var missedIDs = Set<String>()
    @State private var reviewingMisses = false
    @EnvironmentObject private var reviewer: NativeOnDevicePronunciation
    @StateObject private var audio = NativeAudio()
    @EnvironmentObject private var learner: LocalLearningStore
    @Environment(\.dismiss) private var dismiss

    init(kind: NativeFocusedAssessmentKind, cards: [NativeFocusedAssessmentCard]) {
        self.kind = kind
        // Freeze fresh answer order for this session, not every view render.
        _cards = State(initialValue: cards.map {
            NativeFocusedAssessmentCard(item: $0.item, kind: $0.kind, options: $0.options.shuffled())
        })
    }

    private var current: NativeFocusedAssessmentCard? {
        cards.indices.contains(index) ? cards[index] : nil
    }

    private var missedCards: [NativeFocusedAssessmentCard] {
        NativeFocusedAssessmentRetry.cards(from: cards, missedIDs: missedIDs, kind: kind)
    }

    var body: some View {
        VStack(spacing: 16) {
            if reviewingMisses {
                missedReview
            } else if let card = current {
                HStack {
                    Label(kind.title, systemImage: kind.symbol).font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(index + 1) / \(cards.count)")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                ProgressView(value: Double(index + 1), total: Double(max(cards.count, 1)))
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text(kind.instruction).font(.headline)
                        if kind.isRecordedSpeech {
                            speaking(card)
                        } else {
                            objective(card)
                        }
                        if let message = audio.message {
                            Text(message).font(.footnote).foregroundStyle(.secondary)
                        }
                        if let message = learner.saveError {
                            Text(message).font(.footnote).foregroundStyle(.red)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical)
                }
                HStack {
                    Spacer()
                    if kind.isRecordedSpeech {
                        Button("Skip") { advance() }
                            .disabled(audio.isRecording || audio.isStarting)
                        Button(reviewedGeneration == audio.takeGeneration && feedback?.hasScore == true
                               ? (index + 1 == cards.count ? "Save & finish" : "Save & next")
                               : "Save without score") {
                            saveRecording(card)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!audio.usableRecording)
                    } else {
                        Button(selected == nil ? "Skip" : index + 1 == cards.count ? "Finish" : "Next") {
                            advance()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            } else {
                Spacer()
                ContentUnavailableView(
                    "Test finished", systemImage: "checkmark.circle",
                    description: Text(kind.isRecordedSpeech
                        ? "\(answered) of \(cards.count) practice attempts saved. Audio is not retained. No acoustic test grade."
                        : "\(correct) of \(answered) submitted answers correct · \(cards.count - answered) skipped."))
                if !missedCards.isEmpty {
                    Button {
                        audio.discard()
                        reviewingMisses = true
                    } label: {
                        Label("Review missed (\(missedCards.count))", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Done") { dismiss() }.buttonStyle(.bordered)
                } else {
                    Button("Done") { dismiss() }.buttonStyle(.borderedProminent)
                }
                Spacer()
            }
        }
        .padding(.horizontal)
        .navigationTitle(reviewingMisses ? "Review missed" : kind.title + " test")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { audio.discard() }
    }

    private var missedReview: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(missedCards) { card in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(card.item.polish).font(.title2.weight(.semibold))
                            Text(card.item.english).foregroundStyle(.secondary)
                            if let guide = card.item.pronunciation, !guide.isEmpty {
                                Text(guide).font(.caption).foregroundStyle(.secondary)
                            }
                            if card.item.audio != nil {
                                Button {
                                    audio.playReference(card.item, rate: 1)
                                } label: {
                                    Label("Hear Polish", systemImage: "play.circle")
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Divider()
                    }
                    if let message = audio.message {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical)
            }
            Button {
                let retry = missedCards
                guard !retry.isEmpty else { return }
                audio.discard()
                cards = retry.map {
                    NativeFocusedAssessmentCard(item: $0.item, kind: $0.kind,
                                                options: $0.options.shuffled())
                }
                index = 0
                selected = nil
                typedAnswer = ""
                playedReference = false
                feedback = nil
                reviewedGeneration = nil
                answered = 0
                correct = 0
                missedIDs = []
                reviewingMisses = false
            } label: {
                Label("Retest missed words", systemImage: "checkmark.circle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            Button("Back to results") {
                audio.discard()
                reviewingMisses = false
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private func objective(_ card: NativeFocusedAssessmentCard) -> some View {
        if let prompt = card.prompt {
            Text(prompt).font(.largeTitle.weight(.semibold))
        }
        if kind == .listening {
            Button {
                audio.playReference(card.item, rate: 1) { success in
                    if success { playedReference = true }
                }
            } label: {
                Label("Hear Polish", systemImage: "play.circle.fill")
            }
            .buttonStyle(.borderedProminent)
        }
        if kind == .writtenRecall && selected == nil {
            NativeWrittenRecallInput(answer: $typedAnswer) { submit(typedAnswer, card: card) }
        }
        ForEach(card.options, id: \.self) { option in
            Button {
                submit(option, card: card)
            } label: {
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
            .disabled(selected != nil || (kind == .listening && !playedReference))
        }
        // No reference spelling in Listening and no translation in Reading
        // until a real answer has been persisted. Skip reveals nothing.
        if let selected {
            Label(card.answerIsCorrect(selected) ? "Correct" :
                  kind == .writtenRecall ? "Review the taught form" : "Needs practice",
                  systemImage: card.answerIsCorrect(selected) ? "checkmark.circle" : "arrow.clockwise")
            VStack(alignment: .leading, spacing: 5) {
                Text(card.item.polish).font(.title2.weight(.semibold))
                Text(card.item.english).foregroundStyle(.secondary)
            }
            if kind != .listening && card.item.audio != nil {
                Button {
                    audio.playReference(card.item, rate: 1)
                } label: {
                    Label("Hear Polish", systemImage: "play.circle")
                }
                .buttonStyle(.bordered)
            }
        }
    }

    @ViewBuilder private func speaking(_ card: NativeFocusedAssessmentCard) -> some View {
        if card.kind == .spokenRecall && !audio.usableRecording {
            Text(card.item.english).font(.largeTitle.weight(.semibold))
        } else {
            NativeSpeechWord(polish: card.item.polish, feedback: feedback,
                             meaning: audio.usableRecording ? card.item.english : nil)
                .font(.largeTitle.weight(.semibold))
        }
        if audio.isRecording {
            Button {
                audio.stopRecording()
            } label: {
                Label("Stop", systemImage: "stop.fill")
            }
            .buttonStyle(.borderedProminent).tint(.red)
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
        if audio.isStarting {
            ProgressView("Preparing microphone…")
        } else if audio.isPreparingRecording {
            ProgressView("Checking recording…")
        }
        if audio.hasRecording && !audio.isRecording {
            NativeSpeechPracticePanel(item: card.item, audio: audio, feedback: $feedback,
                onReviewPhase: { generation, finished in
                    guard audio.takeGeneration == generation else { return }
                    reviewedGeneration = finished ? generation : nil
                }, allowsRetake: false)
                .id(card.id)
        }
        // Reference playback is withheld until the first usable take.
        // That take is not overwritten after the answer has been revealed.
        if audio.usableRecording {
            HStack {
                Button {
                    audio.playReference(card.item, rate: 1)
                } label: {
                    Label("Hear Polish", systemImage: "play.circle")
                }
                Button {
                    audio.playRecording()
                } label: {
                    Label("Replay", systemImage: "play.fill")
                }
            }
            .buttonStyle(.bordered)
        }
    }

    private func submit(_ option: String, card: NativeFocusedAssessmentCard) {
        guard selected == nil, current?.id == card.id, card.acceptsAnswer(option),
              let evidence = kind.evidence,
              kind != .listening || playedReference else { return }
        let success = card.answerIsCorrect(option)
        NativePracticeSubmission.commit(store: learner, item: card.item, mode: kind.mode,
                                        understood: success, evidence: evidence) {
            selected = option
            typedAnswer = ""
            answered += 1
            if success { correct += 1 }
            else { missedIDs.insert(card.id) }
        }
    }

    private func saveRecording(_ card: NativeFocusedAssessmentCard) {
        guard kind.isRecordedSpeech, audio.usableRecording else { return }
        NativePracticeSubmission.commit(store: learner, item: card.item, mode: .speak,
                                        understood: nil, evidence: kind.evidence) {
            answered += 1
            advance()
        }
    }

    private func advance() {
        audio.discard()
        feedback = nil
        reviewedGeneration = nil
        selected = nil
        typedAnswer = ""
        playedReference = false
        index += 1
    }
}
