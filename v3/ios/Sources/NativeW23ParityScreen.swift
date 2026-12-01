#if DEBUG
import SwiftUI
import UniformTypeIdentifiers

/// Public reference witness for the actual combined candidate. No microphone,
/// learner history or automatic model enablement.
struct NativeW23ParityScreen: View {
    @State private var compute: NativeAcousticParitySuite.Compute = .cpu
    @State private var choosing = false
    @State private var task: Task<Void,Never>?
    @State private var count = 0
    @State private var receipt: NativeW23ParitySuite.Receipt?
    @State private var error: String?

    var body: some View {
        List {
            Section("Combined model parity") {
                Text("Choose the private folder prepared on your Mac. Its receipt identifies the model automatically. Tests use the 13 original public recordings, not your speech.")
                    .font(.footnote).foregroundStyle(.secondary)
                Picker("Compute",selection:$compute) {
                    Text("CPU only").tag(NativeAcousticParitySuite.Compute.cpu)
                    Text("All available units").tag(NativeAcousticParitySuite.Compute.all)
                }.disabled(task != nil)
                Button("Choose folder and verify") { choosing = true }
                    .disabled(task != nil)
                if task != nil {
                    ProgressView(value:Double(count),total:13)
                    Text(count == 0 ? "Preparing local candidate…" : "\(count) of 13 verified")
                    Button("Cancel",role:.cancel) { task?.cancel() }
                }
                if let error { Text(error).foregroundStyle(.secondary) }
            }
            if let receipt {
                Section("Native parity passed") {
                    LabeledContent("Public recordings",value:"\(receipt.rows.count)/13")
                    LabeledContent("Runtime",value:receipt.runtime)
                    LabeledContent("Compute",value:receipt.compute)
                    LabeledContent("Classes",value:String(receipt.classes))
                    LabeledContent("Compile",value:ms(receipt.compileMilliseconds))
                    LabeledContent("Load",value:ms(receipt.loadMilliseconds))
                    LabeledContent("Warm median",value:ms(median(receipt.rows.compactMap { $0.inferenceMilliseconds.last })))
                    LabeledContent("Maximum numerical delta",value:String(format:"%.6f",receipt.rows.map(\.maximumDelta).max() ?? 0))
                    ShareLink(item:encoded(receipt)) { Label("Share verification receipt",systemImage:"square.and.arrow.up") }
                }
            }
            Section {
                Text("A parity pass establishes numerical compatibility only. It does not validate learner pronunciation accuracy or activate the candidate for scoring.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("W23 benchmark")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented:$choosing,allowedContentTypes:[.folder]) { result in
            switch result {
            case .success(let folder): start(folder)
            case .failure: error = "Folder could not be selected."
            }
        }
        .onDisappear { task?.cancel() }
    }

    private func start(_ folder: URL) {
        guard task == nil else { return }
        count = 0; receipt = nil; error = nil
        let mode = compute
        task = Task { @MainActor in
            let granted = folder.startAccessingSecurityScopedResource()
            defer {
                if granted { folder.stopAccessingSecurityScopedResource() }
                task = nil
            }
            do {
                let prepared = try NativeW23LocalReceipt.read(folder:folder)
                let result = try await NativeW23ParitySuite().run(folder:folder,digest:prepared.adapter_sha256,compute:mode) { done,_ in
                    await MainActor.run { count = done }
                }
                try Task.checkCancellation()
                guard result.classes == prepared.classes else {
                    throw NativeAcousticParitySuite.Failure("Model class count differs from the local receipt.")
                }
                receipt = result
            } catch is CancellationError {
                error = "Cancelled. No model enabled."
            } catch let failure as NativeAcousticParitySuite.Failure {
                error = failure.localizedDescription
            } catch {
                self.error = "Unable to verify the matching local candidate."
            }
        }
    }

    private func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[sorted.count/2]
    }
    private func ms(_ value:Double) -> String { String(format:"%.0f ms",value) }
    private func encoded(_ receipt:NativeW23ParitySuite.Receipt) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        return (try? encoder.encode(receipt)).map { String(decoding:$0,as:UTF8.self) } ?? "Receipt unavailable"
    }
}
#endif
