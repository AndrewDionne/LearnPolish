import SwiftUI

struct LessonScreen: View {
    let lesson: Lesson
    var startItemID: String? = nil
    var preferredMode: PracticeMode? = nil
    // Frozen review item IDs captured when the learner opens the review session.
    var dueItemIDs: [String]? = nil
    var resumeAtNextUnseen: Bool = false
    var adaptiveJourney: Bool = false

    @EnvironmentObject private var learner: LocalLearningStore
    @EnvironmentObject private var reviewer: NativeOnDevicePronunciation
    @StateObject private var audio = NativeAudio()
    @State private var index = 0
    @State private var batch = 0
    @State private var mode: PracticeMode = .learn
    @State private var revealed = false
    @State private var studyingFlashCard = false
    @State private var flashMeaningSeen = false
    @State private var selectedOption: String?
    @State private var playbackRate: Float = 1
    @State private var guideVisible = false
    @State private var speechFeedback: NativeSpeechFeedback?
    @State private var finished = false
    @State private var showingSourceIntroduction = false
    @State private var showingAdaptiveReview = false
    @State private var queuedAdaptiveCards: [NativeFocusedAssessmentCard] = []

    private var adaptiveVocabulary: Bool { adaptiveJourney && lesson.kind == "vocabulary" && dueItemIDs == nil }

    private var sourceIntroduction: NativeSourceIntroLesson? {
        learner.sourceExposure?.preparation(for: lesson, mode: mode)
    }

    private var sections: [PracticeSection] {
        NativePracticeRules.sections(for: lesson, mode: mode)
    }

    private var currentItems: [LessonItem] {
        if let dueItemIDs {
            let selected = Set(dueItemIDs)
            return lesson.items.filter { selected.contains($0.id) }
        }
        return sections[min(batch, max(0, sections.count - 1))].items
    }

    private var item: LessonItem { currentItems[index] }

    var body: some View {
        VStack(spacing: 12) {
            if showingSourceIntroduction, let original = sourceIntroduction, dueItemIDs == nil {
                SourceFirstIntroductionView(introduction: original) {
                    showingSourceIntroduction = false
                }
            } else if !finished {
                HStack {
                    Text("\(index + 1) / \(currentItems.count)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(lesson.title)
                        .font(.subheadline)
                        .lineLimit(1)
                }
                ProgressView(value: Double(index + 1), total: Double(currentItems.count))

                Label(mode == .speak ? "Speak · hear, understand and practise" :
                      mode == .learn ? "Learn · match the English meaning" :
                      "Read · understand the passage",
                      systemImage: mode.symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)

                if !adaptiveVocabulary && dueItemIDs == nil && sections.count > 1 {
                    Picker("Numbers practice", selection: $batch) {
                        ForEach(sections) { section in
                            Text(section.title).tag(section.id)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        switch mode {
                        case .learn: learnCard
                        case .listen: listenCard
                        case .read: readCard
                        case .speak: speakCard
                        }
                        if let message = audio.message {
                            Label(message, systemImage: "info.circle")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        if let error = learner.saveError {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                                .foregroundStyle(.red)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 28)
                }

                HStack {
                    Button {
                        if index > 0 { index -= 1; finished = false }
                    } label: {
                        Label("Previous", systemImage: "chevron.left")
                    }
                    .disabled(index == 0)
                    Spacer()
                    Button {
                        advance()
                    } label: {
                        Label(adaptiveVocabulary ? "Continue" : index + 1 == currentItems.count ? "Finish" : "Next",
                              systemImage: "chevron.right")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(adaptiveVocabulary && (audio.isRecording || audio.isStarting || audio.isPreparingRecording))
                }
                .padding(.bottom, 8)
            } else {
                Spacer()
                ContentUnavailableView("Session finished", systemImage: "checkmark.circle",
                                       description: Text("Your progress is saved on this iPhone."))
                if !adaptiveJourney {
                    Button("Practise again") { index = 0; finished = false; resetCard() }
                        .buttonStyle(.borderedProminent)
                }
                if !adaptiveVocabulary && dueItemIDs == nil && batch + 1 < sections.count {
                    Button("Next section") {
                        batch += 1
                        index = 0
                        finished = false
                        resetCard()
                        remember()
                    }
                    .buttonStyle(.bordered)
                }
                if adaptiveJourney && dueItemIDs == nil {
                    NavigationLink(value: PracticeRoute.adaptiveJourney(afterNodeID: nil)) {
                        Label("Continue", systemImage: "arrow.right")
                    }
                    .buttonStyle(.borderedProminent)
                } else if dueItemIDs == nil,
                          let following = learner.unifiedJourney?.next(after: .lesson(lesson.id)) {
                    NavigationLink(value: following.route) {
                        Label("Next: \(following.title)", systemImage: "arrow.right")
                    }
                    .buttonStyle(.bordered)
                } else if dueItemIDs == nil,
                          learner.unifiedJourney?.node(for: .lesson(lesson.id)) == nil,
                          let following = learner.coreJourney?.next(after: lesson.id) {
                    NavigationLink {
                        if following.microDialogues?.isEmpty == false {
                            NativeDialoguePracticeScreen(lesson: following)
                        } else {
                            LessonScreen(lesson: following, resumeAtNextUnseen: true)
                        }
                    } label: {
                        Label("Next lesson", systemImage: "arrow.right")
                    }
                    .buttonStyle(.bordered)
                }
                Spacer()
            }
        }
        .padding(.horizontal)
        .navigationTitle(lesson.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if adaptiveVocabulary {
                mode = .speak
                if !moveToNextIntroduction() { finished = true }
                showingSourceIntroduction = sourceIntroduction != nil && !finished
                return
            }
            // Scheduled due-review cards remain Learn. Regular source-backed
            // journeys choose a response type automatically for each item.
            mode = .learn
            let resumeID = startItemID ??
                (resumeAtNextUnseen ? nil : learner.practiceCursor(for: lesson.id)?.itemID)
            if dueItemIDs == nil {
                batch = NativeExercisePlan.firstUnvisitedBatch(
                    for: lesson, records: learner.profile.records)
                if let resumeID,
                   let section = sections.firstIndex(where: { section in
                       section.items.contains(where: { $0.id == resumeID })
                   }) {
                    batch = section
                }
            }
            let available = currentItems
            if !resumeAtNextUnseen, let resumeID,
               let position = available.firstIndex(where: { $0.id == resumeID }) {
                index = position
            } else if dueItemIDs == nil {
                index = NativeExercisePlan.nextUnattemptedIndex(
                    items: available, lesson: lesson, records: learner.profile.records)
            } else {
                index = NativePracticeRules.nextUnseenIndex(
                    items: available, progress: learner.profile.records, mode: .learn)
            }
            mode = dueItemIDs == nil
                ? NativeExercisePlan.mode(for: lesson, item: item,
                                         records: learner.profile.records) : .learn
            showingSourceIntroduction = dueItemIDs == nil && sourceIntroduction != nil
            remember()
        }
        .onDisappear { audio.discard() }
        .sheet(isPresented: $showingAdaptiveReview) {
            NavigationStack {
                NativeAdaptiveJourneyScreen(afterNodeID: nil,
                    onCompletion: { showingAdaptiveReview = false }, preparedCards: queuedAdaptiveCards)
            }
        }
        .onChange(of: index) { _, _ in
            mode = adaptiveVocabulary ? .speak : dueItemIDs == nil
                ? NativeExercisePlan.mode(for: lesson, item: item,
                                         records: learner.profile.records) : .learn
            resetCard()
            remember()
        }
        .onChange(of: batch) { _, _ in
            if adaptiveVocabulary { return }
            index = 0
            mode = dueItemIDs == nil
                ? NativeExercisePlan.mode(for: lesson, item: item,
                                         records: learner.profile.records) : .learn
            finished = false
            resetCard()
            remember()
        }
    }

    private var learnCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(item.polish)
                .font(.largeTitle.weight(.semibold))
                .textSelection(.enabled)
            if item.audio != nil { referenceControls }
            let sourceIndex = lesson.items.firstIndex(where: { $0.id == item.id }) ?? index
            let choices = dueItemIDs == nil
                ? NativeExercisePlan.readyChoices(
                    for: lesson, itemIndex: sourceIndex,
                    records: learner.profile.records)
                : NativeExercisePlan.reviewChoices(
                    for: lesson, itemIndex: sourceIndex,
                    records: learner.profile.records)
            if studyingFlashCard || choices.count < 3 {
                Label("Flip-card study · ungraded", systemImage: "rectangle.on.rectangle")
                    .font(.subheadline).foregroundStyle(.secondary)
                if revealed {
                    Text(item.english).font(.title3)
                    if dueItemIDs != nil {
                        Text("Self-rated review · not a graded matching question")
                            .font(.footnote).foregroundStyle(.secondary)
                        ratingControls(for: .learn)
                    } else {
                        Text("Seeing the answer does not count as a correct response.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    Button("Flip to English") {
                        revealed = true
                        flashMeaningSeen = true
                    }
                    .buttonStyle(.borderedProminent)
                }
                if choices.count >= 3 && !flashMeaningSeen {
                    Button("Back to matching") { studyingFlashCard = false }
                        .buttonStyle(.bordered)
                }
            } else {
                Text("Choose the English meaning")
                    .font(.headline)
                ForEach(choices, id: \.self) { choice in
                    Button {
                        guard selectedOption == nil, !flashMeaningSeen else { return }
                        NativePracticeSubmission.commit(
                            store: learner, item: item, mode: .learn,
                            understood: choice == item.english, evidence: .matching) {
                                selectedOption = choice
                            }
                    } label: {
                        HStack {
                            Text(choice).multilineTextAlignment(.leading)
                            Spacer()
                            if selectedOption == choice {
                                Image(systemName: choice == item.english
                                      ? "checkmark.circle.fill" : "xmark.circle.fill")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                    .disabled(selectedOption != nil)
                }
                if let selectedOption {
                    Label(selectedOption == item.english ? "Correct" : "Needs practice",
                          systemImage: selectedOption == item.english
                          ? "checkmark.circle" : "arrow.clockwise")
                    Text("Meaning: " + item.english).font(.title3)
                } else {
                    Button("Study as a flip card instead") {
                        studyingFlashCard = true
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var listenCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Listen", systemImage: "headphones").font(.headline)
            Text("Listen to the Polish recording and choose its meaning.")
                .foregroundStyle(.secondary)
            referenceControls
            let choices = listenChoices
            if choices.count >= 2 {
                ForEach(choices, id: \.self) { choice in
                    Button {
                        guard selectedOption == nil else { return }
                        NativePracticeSubmission.commit(
                            store: learner, item: item, mode: .listen,
                            understood: choice == (item.comprehension.flatMap {
                                $0.options.indices.contains($0.correctIndex)
                                    ? $0.options[$0.correctIndex] : nil
                            } ?? item.english)) {
                                selectedOption = choice
                            }
                    } label: {
                        HStack {
                            Text(choice)
                                .multilineTextAlignment(.leading)
                            Spacer()
                            if selectedOption == choice {
                                Image(systemName: choice == (item.comprehension.flatMap {
                                    $0.options.indices.contains($0.correctIndex)
                                        ? $0.options[$0.correctIndex] : nil
                                } ?? item.english) ? "checkmark.circle" : "xmark.circle")
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                    .disabled(selectedOption != nil)
                }
                if selectedOption != nil {
                    Text(item.polish).font(.title2.bold())
                    Text("Meaning: " + item.english)
                }
            } else {
                Text("Choose when to reveal the written meaning.")
                if revealed {
                    Text(item.polish).font(.title2)
                    Text(item.english)
                    ratingControls(for: .listen)
                } else {
                    Button("Reveal meaning") { revealed = true }
                        .buttonStyle(.bordered)
                }
            }
        }
    }

    private var readCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Read", systemImage: "book").font(.headline)
            Text(item.polish)
                .font(.title2)
                .textSelection(.enabled)
            if item.audio != nil { referenceControls }
            if let check = item.comprehension, check.options.indices.contains(check.correctIndex) {
                Text(check.prompt).font(.headline)
                ForEach(check.options, id: \.self) { option in
                    Button(option) {
                        guard selectedOption == nil else { return }
                        NativePracticeSubmission.commit(
                            store: learner, item: item, mode: .read,
                            understood: option == check.options[check.correctIndex]) {
                                selectedOption = option
                            }
                    }
                    .buttonStyle(.bordered)
                    .disabled(selectedOption != nil)
                }
                if selectedOption != nil {
                    Text(item.english)
                    Text(check.feedback).foregroundStyle(.secondary)
                }
            } else if revealed {
                Text(item.english).font(.title3)
                ratingControls(for: .read)
            } else {
                Button("Show translation") { revealed = true }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private var speakCard: some View {
        VStack(alignment: .leading, spacing: 20) {
            NativeSpeechWord(polish: item.polish, feedback: speechFeedback,
                             meaning: item.english)
                .font(.largeTitle.weight(.semibold))
            if item.audio != nil { referenceControls }
            if let pronunciation = item.pronunciation, !pronunciation.isEmpty {
                Toggle("Pronunciation guide", isOn: $guideVisible)
                if guideVisible {
                    Text(pronunciation).font(.title3).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 12) {
                if audio.isRecording {
                    Button {
                        audio.stopRecording()
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                } else {
                    Button {
                        audio.requestPronunciationRecord(reviewer: reviewer,
                            eligible: item.referenceReview != "practice_only")
                    } label: {
                        Label(audio.hasRecording ? "Record again" : "Record", systemImage: "mic")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(audio.isStarting || audio.isPreparingRecording)
                }
                if audio.hasRecording && !audio.isRecording {
                    Button {
                        audio.playRecording()
                    } label: {
                        Label("Replay", systemImage: "play.fill")
                    }
                    .buttonStyle(.bordered)
                }
            }
            if audio.isStarting {
                ProgressView("Preparing microphone…")
            } else if audio.isPreparingRecording {
                ProgressView("Checking recording…")
            } else if audio.isRecording {
                Text("Recording… up to 10 seconds")
                    .foregroundStyle(.secondary)
            }
            if audio.hasRecording && !audio.isRecording {
                NativeSpeechPracticePanel(item: item, audio: audio, feedback: $speechFeedback)
                    .id(item.id)
                Button(NativeSpeakCompletion.title(feedback: speechFeedback,
                    practiceOnly: item.referenceReview == "practice_only")) {
                    NativePracticeSubmission.commit(
                        store: learner, item: item, mode: .speak, understood: nil) {
                            finishSpeakOrReinforce()
                        }
                }
                .buttonStyle(.bordered)
                .disabled(!audio.usableRecording)
            }
        }
    }

    private var referenceControls: some View {
        HStack(spacing: 12) {
            Button {
                audio.playReference(item, rate: playbackRate)
            } label: {
                Label("Play Polish", systemImage: "play.circle.fill")
            }
            .buttonStyle(.bordered)
            Picker("Speed", selection: $playbackRate) {
                Text("0.75×").tag(Float(0.75))
                Text("1×").tag(Float(1))
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 150)
        }
    }

    private var listenChoices: [String] {
        NativePracticeRules.choices(for: lesson, item: item, itemIndex: index)
    }

    private func ratingControls(for mode: PracticeMode) -> some View {
        HStack(spacing: 12) {
            Button("Needs practice") {
                NativePracticeSubmission.commit(
                    store: learner, item: item, mode: mode, understood: false) {
                        advance()
                    }
            }
            .buttonStyle(.bordered)
            Button("Understood") {
                NativePracticeSubmission.commit(
                    store: learner, item: item, mode: mode, understood: true) {
                        advance()
                    }
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func rate(_ success: Bool) {
        NativePracticeSubmission.commit(
            store: learner, item: item, mode: .learn, understood: success) {
                advance()
            }
    }

    /// A recorded first encounter earns only Speak practice. When the same
    /// phrase now has two already practised original English alternatives,
    /// immediately reinforce it with an objective Learn question. A Skip/Next
    /// tap still advances without awarding an attempt.
    private func finishSpeakOrReinforce() {
        if adaptiveVocabulary { advance(); return }
        guard dueItemIDs == nil,
              NativeExercisePlan.mode(for: lesson, item: item,
                                      records: learner.profile.records) == .learn
        else {
            advance()
            return
        }
        mode = .learn
        resetCard()
        remember()
    }

    /// Select the first not-yet-introduced source item, independent of
    /// any optional manual practice cursor or retrieval outcome.
    @discardableResult
    private func moveToNextIntroduction() -> Bool {
        guard let next = lesson.items.first(where: {
            !NativeOpenBookIntroductions.contains($0.id, records: learner.profile.records,
                                                  explicitIDs: learner.openBookIntroducedIDs)
        }), let section = sections.firstIndex(where: { $0.items.contains { $0.id == next.id } }),
              let position = sections[section].items.firstIndex(where: { $0.id == next.id })
        else { return false }
        batch = section
        index = position
        mode = .speak
        finished = false
        resetCard()
        remember()
        return true
    }

    private func advance() {
        if adaptiveVocabulary {
            guard learner.confirmOpenBookIntroduction(item) else { return }
            if moveToNextIntroduction() {
                queuedAdaptiveCards = learner.adaptiveInsertionCards(inline: true)
                showingAdaptiveReview = !queuedAdaptiveCards.isEmpty
            } else {
                audio.discard()
                finished = true
            }
            return
        }
        if index < currentItems.count - 1 {
            index += 1
        } else {
            audio.discard()
            finished = true
        }
    }

    private func remember() {
        // Scheduled reviews should never overwrite a paused learning set.
        guard !finished, dueItemIDs == nil else { return }
        learner.rememberPosition(lesson: lesson, item: item, mode: mode)
    }

    private func resetCard() {
        speechFeedback = nil
        revealed = false
        selectedOption = nil
        studyingFlashCard = false
        flashMeaningSeen = false
        guideVisible = false
        audio.discard()
    }
}
