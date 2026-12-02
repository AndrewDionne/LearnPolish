import SwiftUI

struct NativeSpeechWord: View {
    let polish: String
    let feedback: NativeSpeechFeedback?
    var meaning: String? = nil

    private var result: NativePronunciationPresentation? {
        NativePronunciationPresentation(polish: polish, feedback: feedback)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            formatted
                .accessibilityLabel(polish)
                .textSelection(.enabled)
            if let meaning, !meaning.isEmpty {
                Text(meaning)
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            if let result {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(result.score)/100")
                        .font(.title3.monospacedDigit().weight(.semibold))
                    Text(result.onDevice ? "Recognition match" : "Experimental estimate")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .foregroundStyle(.primary)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(result.onDevice
                    ? "On-device Polish speech recognition match \(result.score) out of 100"
                    : "Experimental overall pronunciation estimate \(result.score) out of 100")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var formatted: Text {
        guard let result else { return Text(polish) }
        var word = Text("")
        for (index, segment) in result.segments.enumerated() {
            let tint: Color
            switch segment.hint {
            case .close: tint = .green
            case .review: tint = .orange
            case .focus: tint = .red
            case .uncertain: tint = .secondary
            }
            if index > 0 { word = word + Text("\u{2009}") }
            word = word + Text(segment.polish).foregroundColor(tint)
        }
        return word
    }
}
