#if DEBUG
import SwiftUI

/// Developer-only display, using the same actual Speak pathway as learners.
/// No microphone recording, model activation, or upload from this screen.
struct NativePronunciationTimingScreen: View {
    @EnvironmentObject private var reviewer: NativeOnDevicePronunciation

    var body: some View {
        List {
            Section("Stop to first review") {
                Text("Record in a normal Speak exercise, then return here. Results stay in memory until the app closes or you reset them.")
                    .font(.footnote).foregroundStyle(.secondary)
                LabeledContent("Model", value: phase)
            }
            timingSection("Model ready at Stop", warm: true)
            timingSection("Model not ready at Stop", warm: false)
            Section {
                Button("Reset timing samples", role: .destructive) { reviewer.resetTiming() }
                    .disabled(reviewer.timing.samples.isEmpty)
            } footer: {
                Text("Last 40 completed first reviews. Timing includes take preparation and recognition, up to feedback publication, not screen rendering. Cancelled, quality-rejected and retried reviews are excluded. Percentiles use scored reviews only; small samples are exploratory.")
            }
        }
        .navigationTitle("Pronunciation timing")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var phase: String {
        switch reviewer.preparationPhase {
        case .idle: return "Not loaded"
        case .preparing: return "Preparing"
        case .ready: return "Ready"
        case .failed: return "Unavailable"
        }
    }

    private func milliseconds(_ value: Int?) -> String {
        value.map { "\($0) ms" } ?? "—"
    }

    private func timingSection(_ title: String, warm: Bool) -> some View {
        let result = reviewer.timing.summary(warm: warm)
        return Section(title) {
            LabeledContent("Completed reviews", value: String(result.attempts))
            LabeledContent("Scored", value: String(result.scored))
            LabeledContent("Inconclusive", value: String(result.inconclusive))
            LabeledContent("Failed", value: String(result.failed))
            LabeledContent("Median", value: milliseconds(result.scoredP50))
            LabeledContent("95th percentile", value: milliseconds(result.scoredP95))
        }
    }
}
#endif
