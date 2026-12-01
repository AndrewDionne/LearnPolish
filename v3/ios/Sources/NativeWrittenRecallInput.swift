import SwiftUI

/// The same simple no-options entry in both automatic and voluntary tests.
/// No Polish reference, suggested translation, correction or score before
/// the learner submits. Text is transient and never stored in the journal.
struct NativeWrittenRecallInput: View {
    @Binding var answer: String
    let submit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Polish", text: $answer)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
                .submitLabel(.done)
                .onSubmit { if NativeWrittenRecall.usable(answer) { submit() } }
            Button("Check answer", action: submit)
                .buttonStyle(.borderedProminent)
                .disabled(!NativeWrittenRecall.usable(answer))
        }
    }
}
