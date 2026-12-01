import SwiftUI

/// The alphabet plays original COMPLETE recorded words as examples.
/// It never represents these as isolated letter/phoneme recordings.
struct SoundStudioScreen: View {
    @EnvironmentObject private var learner: LocalLearningStore
    @State private var section = 0

    var body: some View {
        Group {
            if let sound = learner.soundStudio {
                VStack(spacing: 12) {
                    Picker("Sound study", selection: $section) {
                        Text("Alphabet").tag(0)
                        Text("Sound lab").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    if section == 0 {
                        AlphabetExamplesScreen(sound: sound)
                    } else {
                        List(sound.soundLessons) { lesson in
                            NavigationLink {
                                SoundContrastScreen(lesson: lesson)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(lesson.title).font(.headline)
                                    Text("\(lesson.groups.count) sounds · \(lesson.questions.count) recordings")
                                        .foregroundStyle(.secondary).font(.caption)
                                }
                                .padding(.vertical, 6)
                            }
                        }
                    }
                }
            } else {
                ContentUnavailableView("Sound lessons unavailable", systemImage: "waveform",
                    description: Text(learner.catalogError ?? "Source recordings have not been prepared."))
            }
        }
        .navigationTitle("Sounds")
    }
}

private struct AlphabetExamplesScreen: View {
    let sound: NativeSoundStudio
    @StateObject private var audio = NativeAudio()
    @State private var playbackRate: Float = 1
    var body: some View {
        List {
            Text("Hear the highlighted letter in a complete Polish word. These are original word recordings, not individual letter names.")
                .font(.footnote).foregroundStyle(.secondary)
            HStack {
                Text("Playback").font(.subheadline)
                Spacer()
                Picker("Speed", selection: $playbackRate) {
                    Text("0.75×").tag(Float(0.75))
                    Text("1×").tag(Float(1))
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 150)
            }
            Section("Polish alphabet") {
                ForEach(sound.letters.indices, id: \.self) { index in
                    AlphabetExampleRow(item: sound.letters[index], audio: audio, playbackRate: playbackRate)
                }
            }
            Section("Common combinations") {
                ForEach(sound.combinations.indices, id: \.self) { index in
                    AlphabetExampleRow(item: sound.combinations[index], audio: audio, playbackRate: playbackRate)
                }
            }
        }
        .onDisappear { audio.discard() }
    }
}

private struct AlphabetExampleRow: View {
    let item: NativeSoundRecord
    @ObservedObject var audio: NativeAudio
    let playbackRate: Float

    var body: some View {
        HStack(spacing: 12) {
            Text(item.label ?? "")
                .font(.title2.bold())
                .foregroundStyle(.indigo)
                .frame(width: 64, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                SoundFocusedText(polish: item.polish, focus: item.focus)
                    .font(.headline)
                Text(item.english).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button {
                audio.playFile(item.audio, rate: playbackRate)
            } label: {
                Image(systemName: "play.circle.fill").font(.title2)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Hear \(item.polish)")
        }
        .padding(.vertical, 6)
    }
}

struct SoundFocusedText: View {
    let polish: String
    let focus: String

    var body: some View {
        Group {
            if !focus.isEmpty, let range = polish.range(of: focus),
               polish.range(of: focus, range: range.upperBound..<polish.endIndex) == nil {
                Text(String(polish[..<range.lowerBound]))
                + Text(focus).bold().foregroundColor(.indigo)
                + Text(String(polish[range.upperBound...]))
            } else {
                Text(polish)
            }
        }
    }
}

struct SoundContrastScreen: View {
    let lesson: NativeSoundLesson
    @EnvironmentObject private var learner: LocalLearningStore
    @StateObject private var audio = NativeAudio()
    @State private var quiz = false
    @State private var playbackRate: Float = 1
    @State private var round = NativeSoundEarRound(questions: [])
    @State private var reviewingMisses = false

    private func originalGroupWords(_ group: SoundGroup) -> [LessonItem] {
        guard let original = learner.lessons.first(where: { $0.id == lesson.lessonId }) else {
            return []
        }
        return group.itemIds.compactMap { id in original.items.first(where: { $0.id == id }) }
    }

    private func startRound(_ cards: [NativeSoundRecord]) {
        audio.discard()
        round = NativeSoundEarRound(questions: cards.shuffled())
        reviewingMisses = false
    }

    var body: some View {
        VStack(spacing: 12) {
            Picker("Exercise", selection: $quiz) {
                Text("Compare words").tag(false)
                Text("Test my ear").tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            HStack {
                Text("Playback").font(.subheadline)
                Spacer()
                Picker("Speed", selection: $playbackRate) {
                    Text("0.75×").tag(Float(0.75))
                    Text("1×").tag(Float(1))
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 150)
            }
            .padding(.horizontal)
            if quiz {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if reviewingMisses {
                            Text("Review missed sounds").font(.headline)
                            ForEach(round.missed) { word in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(lesson.groups.first(where: { $0.id == word.groupId })?.label ?? "")
                                        .font(.caption).foregroundStyle(.secondary)
                                    SoundFocusedText(polish: word.polish, focus: word.focus).font(.title2)
                                    Text(word.english).foregroundStyle(.secondary)
                                    Button {
                                        audio.playFile(word.audio, rate: playbackRate)
                                    } label: { Label("Hear word", systemImage: "play.circle") }
                                    .buttonStyle(.bordered)
                                    if let group = lesson.groups.first(where: { $0.id == word.groupId }),
                                       let original = NativeSoundWordPractice.original(itemID: word.id,
                                          lessonID: lesson.lessonId, groupID: group.id, lessons: learner.lessons) {
                                        NavigationLink {
                                            SoundWordPracticeScreen(item: original, group: group)
                                        } label: { Label("Practise speaking", systemImage: "mic") }
                                        .buttonStyle(.bordered)
                                    }
                                }
                                Divider()
                            }
                            Button("Retest missed sounds") { startRound(round.missed) }
                                .buttonStyle(.borderedProminent)
                            Button("Back to results") {
                                audio.discard()
                                reviewingMisses = false
                            }
                        } else if let card = round.current {
                            Text("\(round.position + 1) / \(round.questions.count)")
                                .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            ProgressView(value: Double(round.answered), total: Double(round.questions.count))
                            Text("Listen to the word. Which sound does it contain?")
                                .font(.headline)
                            Button {
                                let generation = round.generation
                                audio.playFile(card.audio, rate: playbackRate) { success in
                                    round.playbackStarted(success: success, generation: generation)
                                }
                            } label: { Label("Hear word", systemImage: "play.circle.fill") }
                            .buttonStyle(.borderedProminent)
                            ForEach(lesson.groups) { group in
                                Button(group.label) {
                                    _ = round.answer(group.id, allowedGroups: Set(lesson.groups.map(\.id)))
                                }
                                .buttonStyle(.bordered)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .disabled(!round.heard || round.choice != nil)
                            }
                            if round.choice != nil {
                                Text(round.choice == card.groupId ? "Correct." : "This word demonstrates:")
                                    .font(.headline)
                                Text(lesson.groups.first(where: { $0.id == card.groupId })?.label ?? "")
                                    .font(.title2)
                                SoundFocusedText(polish: card.polish, focus: card.focus).font(.title)
                                Text(card.english).foregroundStyle(.secondary)
                                Button(round.position + 1 == round.questions.count ? "See results" : "Next word") {
                                    audio.discard()
                                    round.advance()
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        } else if !round.questions.isEmpty {
                            Text("\(round.correct) / \(round.questions.count) correct")
                                .font(.largeTitle.bold())
                            Text("Listening recognition only").foregroundStyle(.secondary)
                            if !round.missed.isEmpty {
                                Button("Review missed (\(round.missed.count))") {
                                    audio.discard()
                                    reviewingMisses = true
                                }.buttonStyle(.borderedProminent)
                            }
                            Button("Practice all again") { startRound(lesson.questions) }
                                .buttonStyle(.bordered)
                        }
                        Text("Listening practice, not a pronunciation score.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                }
            } else {
                List {
                    if !lesson.intro.isEmpty {
                        Text(lesson.intro).foregroundStyle(.secondary)
                    }
                    ForEach(lesson.groups) { group in
                        Section {
                            Text(group.hint).font(.footnote).foregroundStyle(.secondary)
                            // Compare ALL original V2 group examples; only the 25
                            // source-audited ear questions enter the quiz.
                            ForEach(originalGroupWords(group)) { item in
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        SoundFocusedText(polish: item.polish, focus: item.soundFocus ?? "")
                                            .font(.headline)
                                        Text(item.english).font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button {
                                        if let source = item.audio {
                                            audio.playFile(source, rate: playbackRate)
                                        }
                                    } label: {
                                        Image(systemName: "play.circle.fill")
                                    }
                                    .buttonStyle(.borderless)
                                    .disabled(item.audio == nil)
                                    .accessibilityLabel("Hear \(item.polish)")
                                    if let original = NativeSoundWordPractice.original(itemID: item.id,
                                       lessonID: lesson.lessonId, groupID: group.id, lessons: learner.lessons) {
                                        NavigationLink {
                                            SoundWordPracticeScreen(item: original, group: group)
                                        } label: { Image(systemName: "mic.circle") }
                                        .buttonStyle(.borderless)
                                        .accessibilityLabel("Practise speaking \(item.polish)")
                                    }
                                }
                                .padding(.vertical, 3)
                            }
                        } header: {
                            Text(group.label)
                        }
                    }
                }
            }
            if let message = audio.message {
                Text(message).foregroundStyle(.secondary).font(.footnote).padding(.horizontal)
            }
        }
        .navigationTitle(lesson.title)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: quiz) { _, enabled in
            if enabled { startRound(lesson.questions) }
            else { audio.discard(); reviewingMisses = false }
        }
        .onDisappear { audio.discard() }
    }
}
