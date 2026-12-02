import SwiftUI

/// Optional whole-word speaking practice within Sound Lab. Reuses the same
/// recognition panel and presentation as the normal learning journey. No
/// course progression, XP, or claimed sound-specific acoustic score.
struct SoundWordPracticeScreen: View {
    let item: LessonItem
    let group: SoundGroup
    @EnvironmentObject private var reviewer: NativeOnDevicePronunciation
    @StateObject private var audio = NativeAudio()
    @State private var feedback: NativeSpeechFeedback?
    @State private var rate: Float = 1
    @State private var guide = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(group.label).font(.headline).foregroundStyle(.indigo)
                Text(group.hint).font(.subheadline).foregroundStyle(.secondary)
                if feedback == nil {
                    SoundFocusedText(polish: item.polish, focus: item.soundFocus ?? "")
                        .font(.largeTitle.weight(.semibold))
                    Text(item.english).font(.title3).foregroundStyle(.secondary)
                } else {
                    NativeSpeechWord(polish: item.polish, feedback: feedback, meaning: item.english)
                        .font(.largeTitle.weight(.semibold))
                }
                HStack {
                    Button {
                        audio.playReference(item, rate: rate)
                    } label: { Label("Play Polish", systemImage: "play.circle.fill") }
                    .buttonStyle(.bordered)
                    .disabled(audio.isRecording || audio.isStarting || audio.isPreparingRecording)
                    Picker("Speed", selection: $rate) {
                        Text("0.75×").tag(Float(0.75))
                        Text("1×").tag(Float(1))
                    }
                    .pickerStyle(.segmented).frame(maxWidth: 150)
                }
                if let pronunciation = item.pronunciation, !pronunciation.isEmpty {
                    Toggle("Pronunciation guide", isOn: $guide)
                    if guide { Text(pronunciation).font(.title3).foregroundStyle(.secondary) }
                }
                HStack {
                    if audio.isRecording {
                        Button {
                            audio.stopRecording()
                        } label: { Label("Stop", systemImage: "stop.fill") }
                        .buttonStyle(.borderedProminent).tint(.red)
                    } else {
                        Button {
                            feedback = nil
                            audio.requestPronunciationRecord(reviewer: reviewer, eligible: true)
                        } label: { Label(audio.hasRecording ? "Record again" : "Record", systemImage: "mic") }
                        .buttonStyle(.borderedProminent)
                        .disabled(audio.isStarting || audio.isPreparingRecording)
                        if audio.hasRecording {
                            Button {
                                audio.playRecording()
                            } label: { Label("Replay", systemImage: "play.fill") }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                if audio.isStarting { ProgressView("Preparing microphone…") }
                else if audio.isPreparingRecording { ProgressView("Checking recording…") }
                else if audio.isRecording { Text("Recording… up to 10 seconds").foregroundStyle(.secondary) }
                if audio.hasRecording && !audio.isRecording {
                    NativeSpeechPracticePanel(item: item, audio: audio, feedback: $feedback)
                }
                if let message = audio.message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
                Text("Practise the whole word. Recognition feedback does not measure this individual sound's acoustic accuracy.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Practise word")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { audio.discard(); feedback = nil }
    }
}
