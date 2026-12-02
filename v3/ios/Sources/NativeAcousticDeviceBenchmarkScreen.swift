#if DEBUG
import SwiftUI
import UniformTypeIdentifiers

/// An explicit, local, public-reference-only device benchmark. Never opens
/// the microphone, invokes the learner scorer, or installs model weights.
struct NativeAcousticDeviceBenchmarkScreen: View {
    @EnvironmentObject private var reviewer: NativeOnDevicePronunciation
    @State private var compute: NativeAcousticParitySuite.Compute = .cpu
    @State private var choosing = false
    @State private var task: Task<Void,Never>?
    @State private var completed = 0
    @State private var total = 13
    @State private var receipt: NativeAcousticParitySuite.Receipt?
    @State private var error: String?

    var body: some View {
        List {
            Section("Current product comparison") {
                NavigationLink {
                    NativeW23ParityScreen()
                } label: {
                    Label("W23 public reference benchmark", systemImage: "checkmark.seal")
                }
                NavigationLink {
                    NativeW23ShadowScreen(controller: reviewer.w23Shadow)
                } label: {
                    Label("Compare real practice takes", systemImage: "waveform.path")
                }
            }
            Section("Public reference test") {
                Text("Optional developer experiment. Choose the locally prepared research folder. All 13 original public recordings are tested against their PyTorch outputs. No speech is recorded or uploaded.")
                    .font(.footnote).foregroundStyle(.secondary)
                Picker("Compute", selection: $compute) {
                    Text("CPU only").tag(NativeAcousticParitySuite.Compute.cpu)
                    Text("All available units").tag(NativeAcousticParitySuite.Compute.all)
                }
                .disabled(task != nil)
                Button("Choose research folder") { choosing = true }
                    .disabled(task != nil)
                if task != nil {
                    ProgressView(value: Double(completed), total: Double(total))
                    Text(completed == 0 ? "Preparing local model…" : "\(completed) of \(total) verified")
                    Button("Cancel", role: .cancel) { task?.cancel() }
                }
                if let error { Text(error).foregroundStyle(.secondary) }
            }
            if let receipt {
                Section("Numerical parity passed") {
                    LabeledContent("Public recordings", value: "\(receipt.rows.count)/13")
                    LabeledContent("Compute", value: receipt.compute)
                    LabeledContent("Runtime", value: receipt.runtime + " · " + receipt.build)
                    LabeledContent("Thermal state", value: receipt.initialThermalState + " → " + receipt.finalThermalState)
                    LabeledContent("Compile", value: ms(receipt.compileMilliseconds))
                    LabeledContent("Load", value: ms(receipt.loadMilliseconds))
                    LabeledContent("First inference", value: ms(receipt.rows.first?.inferenceMilliseconds.first ?? 0))
                    LabeledContent("Warm inference median", value: ms(median(receipt.rows.compactMap { $0.inferenceMilliseconds.last })))
                    LabeledContent("Largest numerical delta", value: String(format: "%.6f", receipt.rows.map(\.maximumDelta).max() ?? 0))
                    ShareLink(item: receiptText(receipt)) { Label("Share research receipt", systemImage: "square.and.arrow.up") }
                }
                Section("Public reference timings") {
                    ForEach(receipt.rows, id: \.name) { row in
                        LabeledContent(row.name, value: ms(row.inferenceMilliseconds.last ?? 0))
                    }
                }
            }
            Section {
                Text("This model is not a pronunciation grader. The normal Speak workflow is unchanged. All-compute mode may fail numerical parity; it is not automatically selected or enabled.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Acoustic runtime")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let folder): start(folder)
            case .failure: error = "The research folder could not be selected."
            }
        }
        .onDisappear { task?.cancel() }
    }

    private func start(_ folder: URL) {
        guard task == nil else { return }
        receipt = nil
        error = nil
        completed = 0
        let mode = compute
        task = Task { @MainActor in
            let granted = folder.startAccessingSecurityScopedResource()
            defer {
                if granted { folder.stopAccessingSecurityScopedResource() }
                task = nil
            }
            do {
                let result = try await NativeAcousticParitySuite().run(folder: folder, compute: mode) { count, all in
                    await MainActor.run { completed = count; total = all }
                }
                try Task.checkCancellation()
                receipt = result
            } catch is CancellationError {
                error = "Cancelled. No model was installed."
            } catch let failure as NativeAcousticParitySuite.Failure {
                error = failure.localizedDescription
            } catch {
                // Avoid displaying filesystem paths from the user's Files.
                self.error = "The local model could not complete the benchmark. Check the folder and try CPU-only mode."
            }
        }
    }

    private func ms(_ value: Double) -> String { String(format: "%.0f ms",value) }
    private func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        let middle = sorted.count/2
        return sorted.count%2 == 0 ? (sorted[middle-1]+sorted[middle])/2 : sorted[middle]
    }
    private func receiptText(_ receipt: NativeAcousticParitySuite.Receipt) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
        guard let data = try? encoder.encode(receipt) else { return "Receipt unavailable" }
        return String(decoding: data, as: UTF8.self)
    }
}
#endif
