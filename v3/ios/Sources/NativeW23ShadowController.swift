#if DEBUG
import Foundation
import CoreML
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

/// The compiled package is temporary and lives only as long as this explicit
/// development session. Microphone samples and model output are never stored.
private actor NativeW23ShadowRuntime {
    let encoder: NativeW23AcousticEncoder
    let compiledURL: URL
    private let targets: [String:NativeAcousticTarget]

    private init(encoder: NativeW23AcousticEncoder, compiledURL: URL, targets: [String:NativeAcousticTarget]) {
        self.encoder = encoder
        self.compiledURL = compiledURL
        self.targets = targets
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
            let targets = try loadTargets(folder: folder, identity: encoder.identity)
            return NativeW23ShadowRuntime(encoder: encoder, compiledURL: compiled, targets: targets)
        } catch {
            try? FileManager.default.removeItem(at: compiled)
            throw error
        }
    }

    private struct TargetReceipt: Decodable {
        let adapter_sha256: String
        let draft_target_sha256: String
        let native_reviewed_targets: Int
        let production_enabled: Bool
    }

    private static func loadTargets(folder: URL, identity: NativeW23AdapterIdentity) throws -> [String:NativeAcousticTarget] {
        let url = folder.appendingPathComponent("w23-draft-targets.json")
        guard FileManager.default.fileExists(atPath:url.path) else { return [:] }
        let receiptURL = folder.appendingPathComponent("receipt.json")
        func bounded(_ path:URL, maximum:Int) throws -> Data {
            let info = try path.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true,
                  let size = info.fileSize, (1...maximum).contains(size) else {
                throw NativeAcousticParitySuite.Failure("Invalid local W23 target file")
            }
            let data = try Data(contentsOf:path)
            guard (1...maximum).contains(data.count) else {
                throw NativeAcousticParitySuite.Failure("Invalid local W23 target file size")
            }
            return data
        }
        let receipt = try JSONDecoder().decode(TargetReceipt.self,from:bounded(receiptURL,maximum:16_384))
        let data = try bounded(url,maximum:4_000_000)
        let hash = SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
        guard receipt.adapter_sha256 == identity.adapterDigest,
              receipt.draft_target_sha256 == hash, receipt.native_reviewed_targets == 0,
              !receipt.production_enabled,
              let targets = NativeW23DraftTargetDocument.decode(data,identity:identity) else {
            throw NativeAcousticParitySuite.Failure("W23 draft mapping does not match local receipt")
        }
        return targets
    }

    struct Measurement: Sendable {
        let milliseconds: Int
        let draft: NativeW23DraftEvidence?
    }

    func measure(_ pcm16: [Int16], item: LessonItem) async throws -> Measurement {
        let evidence = try await encoder.evaluate(pcm16: pcm16)
        try Task.checkCancellation()
        let draft = targets[item.id].flatMap {
            NativeW23DraftEvidence.evaluate(target:$0,item:item,identity:encoder.identity,
                frames:evidence.logProbabilities)
        }
        try Task.checkCancellation()
        // Only timing and optional latest uncalibrated draft summary cross
        // the boundary; no raw frames, audio or recognition transcript.
        return .init(milliseconds:Int((evidence.frontendMilliseconds+evidence.inferenceMilliseconds).rounded()),
                     draft:draft)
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
    @Published private(set) var latestDraft: NativeW23DraftEvidence?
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
        latestDraft = nil
        message = nil
    }

    func submit(take: NativePreparedPronunciationTake, item: LessonItem) {
        guard enabled, let runtime else { return }
        guard takeTask == nil else { timings.recordBusySkip(); return }
        let token = generation
        latestDraft = nil
        busy = true
        // Share the already prepared PCM value. No extra conversion or file read.
        takeTask = Task(priority: .utility) { @MainActor in
            defer { busy = false; takeTask = nil }
            do {
                let measurement = try await runtime.measure(take.pcm16,item:item)
                guard !Task.isCancelled, generation == token, enabled else { return }
                timings.record(milliseconds:measurement.milliseconds)
                latestDraft = measurement.draft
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
                Text("If enabled, the next normal Speak recordings are also evaluated locally by the experimental acoustic model after recognition feedback. Only timing, success counts and the latest optional uncalibrated draft evidence are retained in memory. No grade changes, audio retention or upload. Use only your own consenting practice takes.")
                    .font(.footnote).foregroundStyle(.secondary)
                if !controller.enabled && !controller.loading {
                    TextField("Adapter SHA-256", text: $digest)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Choose model folder and enable") { choosing = true }
                        .disabled(digest.utf8.count != 64 || controller.busy)
                    Text("Choose the local WhistleW23.mlpackage folder. Include the optional w23-draft-targets.json and matching receipt.json to inspect draft sound evidence.")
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
                if let draft = controller.latestDraft {
                    Section("Latest take · draft evidence only") {
                        Text(draft.sourceText).font(.title2.weight(.semibold))
                        Text("Raw model log-probability margins, not grades or validated corrections. All supported draft variants are shown.")
                            .font(.footnote).foregroundStyle(.secondary)
                        ForEach(draft.variants.indices,id:\.self) { i in
                            let variant = draft.variants[i]
                            DisclosureGroup("Variant \(i+1)") {
                                ForEach(draft.segments.indices,id:\.self) { j in
                                    if let margin = variant.segmentMeanMargins[j] {
                                        LabeledContent(draft.segments[j],value:String(format:"%+.3f",margin))
                                    }
                                }
                                ForEach(variant.phones.indices,id:\.self) { j in
                                    LabeledContent("/"+variant.phones[j].token+"/",value:String(format:"%+.3f",variant.phones[j].meanCompetitorMargin))
                                }
                            }
                        }
                    }
                }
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
