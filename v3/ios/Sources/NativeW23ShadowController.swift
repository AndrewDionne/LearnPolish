#if DEBUG
import Foundation
import CoreML
import SwiftUI
import UniformTypeIdentifiers

/// The compiled package is temporary and lives only as long as this explicit
/// development session. Microphone samples and model output are never stored.
private actor NativeW23ShadowRuntime {
    let encoder: NativeW23AcousticEncoder
    let compiledURL: URL

    private init(encoder: NativeW23AcousticEncoder, compiledURL: URL) {
        self.encoder = encoder
        self.compiledURL = compiledURL
    }

    deinit { try? FileManager.default.removeItem(at: compiledURL) }

    static func open(folder: URL, digest: String) async throws -> NativeW23ShadowRuntime {
        let granted = folder.startAccessingSecurityScopedResource()
        defer { if granted { folder.stopAccessingSecurityScopedResource() } }
        let package = folder.appendingPathComponent("WhistleW23.mlpackage", isDirectory: true)
        try NativeAcousticParitySuite.checkPackage(package)
        try Task.checkCancellation()
        let compiled = try await MLModel.compileModel(at: package)
        do {
            try Task.checkCancellation()
            let encoder = try NativeW23AcousticEncoder(compiledModelURL: compiled,
                                                       expectedAdapterDigest: digest)
            return NativeW23ShadowRuntime(encoder: encoder, compiledURL: compiled)
        } catch {
            try? FileManager.default.removeItem(at: compiled)
            throw error
        }
    }

    func measure(_ pcm16: [Int16]) async throws -> Int {
        let evidence = try await encoder.evaluate(pcm16: pcm16)
        try Task.checkCancellation()
        // Only elapsed duration crosses the runtime boundary. No logits,
        // word ID, audio, transcript, or claimed pronunciation quality.
        return Int((evidence.frontendMilliseconds + evidence.inferenceMilliseconds).rounded())
    }
}

/// Bounded in-memory timings from real normal learning takes, not a score.
struct NativeW23ShadowTimings: Equatable {
    private(set) var values: [Int] = []
    private(set) var failed = 0
    private(set) var busySkipped = 0

    mutating func record(milliseconds: Int) {
        guard (0...3_600_000).contains(milliseconds) else { return }
        values.append(milliseconds)
        if values.count > 40 { values.removeFirst() }
    }
    mutating func recordFailure() { failed = min(10_000, failed + 1) }
    mutating func recordBusySkip() { busySkipped = min(10_000, busySkipped + 1) }
    var p50: Int? { percentile(0.5) }
    var p95: Int? { percentile(0.95) }
    private func percentile(_ fraction: Double) -> Int? {
        guard !values.isEmpty else { return nil }
        return values.sorted()[max(0,Int(ceil(Double(values.count)*fraction))-1)]
    }
}

@MainActor final class NativeW23ShadowController: ObservableObject {
    @Published private(set) var loading = false
    @Published private(set) var enabled = false
    @Published private(set) var busy = false
    @Published private(set) var timings = NativeW23ShadowTimings()
    @Published private(set) var message: String?
    private var runtime: NativeW23ShadowRuntime?
    private var generation = UUID()
    private var loadTask: Task<Void,Never>?
    private var takeTask: Task<Void,Never>?

    func enable(folder: URL, digest: String) {
        guard !loading, !enabled else { return }
        guard digest.utf8.count == 64,
              digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            message = "Enter the 64-character adapter digest from the local conversion receipt."
            return
        }
        let token = UUID()
        generation = token
        loading = true
        message = nil
        timings = NativeW23ShadowTimings()
        loadTask = Task { @MainActor in
            do {
                let loaded = try await NativeW23ShadowRuntime.open(folder: folder, digest: digest)
                guard !Task.isCancelled, generation == token else { return }
                runtime = loaded
                enabled = true
            } catch {
                guard !Task.isCancelled, generation == token else { return }
                message = "Could not load the matching local W23 package."
            }
            if generation == token {
                loading = false
                loadTask = nil
            }
        }
    }

    func disable() {
        generation = UUID()
        loadTask?.cancel()
        takeTask?.cancel()
        loadTask = nil
        // Let the running take's completion release the slot; do not start a
        // second acoustic task even if the user quickly enables another model.
        runtime = nil
        loading = false
        enabled = false
        timings = NativeW23ShadowTimings()
        message = nil
    }

    func submit(take: NativePreparedPronunciationTake) {
        guard enabled, let runtime else { return }
        guard takeTask == nil else { timings.recordBusySkip(); return }
        let token = generation
        busy = true
        // Share the already prepared PCM value. No extra conversion or file read.
        takeTask = Task(priority: .utility) { @MainActor in
            defer { busy = false; takeTask = nil }
            do {
                let ms = try await runtime.measure(take.pcm16)
                guard !Task.isCancelled, generation == token, enabled else { return }
                timings.record(milliseconds: ms)
            } catch {
                guard !Task.isCancelled, generation == token, enabled else { return }
                timings.recordFailure()
            }
        }
    }
}

struct NativeW23ShadowScreen: View {
    @ObservedObject var controller: NativeW23ShadowController
    @State private var digest = ""
    @State private var choosing = false
    @State private var selectionError: String?

    var body: some View {
        Form {
            Section("Private development comparison") {
                Text("If enabled, the next normal Speak recordings are also evaluated locally by the experimental acoustic model after recognition feedback. Only timing and success counts are retained in memory. No grade changes, audio retention or upload. Use only your own consenting practice takes.")
                    .font(.footnote).foregroundStyle(.secondary)
                if !controller.enabled && !controller.loading {
                    TextField("Adapter SHA-256", text: $digest)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Choose model folder and enable") { choosing = true }
                        .disabled(digest.utf8.count != 64 || controller.busy)
                    Text("Choose the folder containing WhistleW23.mlpackage, prepared locally from the pinned candidate.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    if controller.loading { ProgressView("Compiling local candidate…") }
                    if controller.enabled { Label("Comparison enabled", systemImage: "waveform.path") }
                    Button("Disable and clear session", role: .destructive) { controller.disable() }
                }
                if let message = controller.message { Text(message).foregroundStyle(.secondary) }
                if let selectionError { Text(selectionError).foregroundStyle(.secondary) }
            }
            if controller.enabled {
                Section("Real practice runtime") {
                    LabeledContent("Completed (latest 40)", value: String(controller.timings.values.count))
                    LabeledContent("Failed", value: String(controller.timings.failed))
                    LabeledContent("Skipped while busy", value: String(controller.timings.busySkipped))
                    LabeledContent("Median runtime", value: milliseconds(controller.timings.p50))
                    LabeledContent("95th percentile", value: milliseconds(controller.timings.p95))
                    if controller.busy { ProgressView("Local comparison running") }
                    Text("Return to your ordinary learning exercises. This session is not restored after an app restart.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Acoustic comparison")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let folder):
                selectionError = nil
                controller.enable(folder: folder, digest: digest)
            case .failure:
                selectionError = "The local model folder could not be selected."
            }
        }
    }

    private func milliseconds(_ value: Int?) -> String {
        value.map { "\($0) ms" } ?? "—"
    }
}
#endif
