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
    let adapterDigest: String
    let compute: NativeAcousticParitySuite.Compute
    private let targets: [String:NativeAcousticTarget]

    private init(encoder: NativeW23AcousticEncoder, compiledURL: URL, targets: [String:NativeAcousticTarget],
                 adapterDigest:String, compute:NativeAcousticParitySuite.Compute) {
        self.encoder = encoder
        self.compiledURL = compiledURL
        self.targets = targets
        self.adapterDigest = adapterDigest
        self.compute = compute
    }

    deinit { try? FileManager.default.removeItem(at: compiledURL) }

    static func open(folder: URL, compute:NativeAcousticParitySuite.Compute) async throws -> NativeW23ShadowRuntime {
        let granted = folder.startAccessingSecurityScopedResource()
        defer { if granted { folder.stopAccessingSecurityScopedResource() } }
        let receipt = try NativeW23LocalReceipt.read(folder:folder)
        let package = folder.appendingPathComponent("WhistleW23.mlpackage", isDirectory: true)
        try NativeAcousticParitySuite.checkPackage(package)
        try Task.checkCancellation()
        let compiled = try await MLModel.compileModel(at: package)
        do {
            try Task.checkCancellation()
            let encoder = try NativeW23AcousticEncoder(compiledModelURL: compiled,
                                                       expectedAdapterDigest: receipt.adapter_sha256, computeUnits:compute.units)
            guard encoder.identity.classCount == receipt.classes else {
                throw NativeAcousticParitySuite.Failure("Model class count differs from the local receipt.")
            }
            let targets = try loadTargets(folder: folder, identity: encoder.identity, receipt:receipt)
            return NativeW23ShadowRuntime(encoder: encoder, compiledURL: compiled, targets: targets,
                adapterDigest:receipt.adapter_sha256,compute:compute)
        } catch {
            try? FileManager.default.removeItem(at: compiled)
            throw error
        }
    }

    private static func loadTargets(folder: URL, identity: NativeW23AdapterIdentity,
                                    receipt:NativeW23LocalReceipt) throws -> [String:NativeAcousticTarget] {
        let url = folder.appendingPathComponent("w23-draft-targets.json")
        guard FileManager.default.fileExists(atPath:url.path) else { return [:] }
        let data = try NativeW23LocalReceipt.bounded(url,maximum:4_000_000)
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
        let start = ProcessInfo.processInfo.systemUptime
        let evidence = try await encoder.evaluate(pcm16: pcm16)
        try Task.checkCancellation()
        let draft = targets[item.id].flatMap {
            NativeW23DraftEvidence.evaluate(target:$0,item:item,identity:encoder.identity,
                frames:evidence.logProbabilities)
        }
        try Task.checkCancellation()
        // Only timing and optional latest uncalibrated draft summary cross
        // the boundary; no raw frames, audio or recognition transcript.
        return .init(milliseconds:Int(((ProcessInfo.processInfo.systemUptime-start)*1000).rounded()),
                     draft:draft)
    }
}

/// Bounded in-memory timings from real normal learning takes, not a score.
struct NativeW23ShadowTimings: Equatable, Encodable {
    private(set) var values: [Int] = []
    private(set) var sequentialStopToResult: [Int] = []
    private(set) var recognitionStopToResult: [Int] = []
    private(set) var completed = 0
    private(set) var draftAvailable = 0
    private(set) var failed = 0
    private(set) var busySkipped = 0

    mutating func record(milliseconds: Int, draftAvailable: Bool = false,
                         recognitionMilliseconds: Int? = nil, sequentialMilliseconds: Int? = nil) {
        guard (0...3_600_000).contains(milliseconds) else { return }
        completed = min(10_000, completed+1)
        if draftAvailable { self.draftAvailable = min(completed,self.draftAvailable+1) }
        Self.append(milliseconds,to:&values)
        if let recognitionMilliseconds, let sequentialMilliseconds,
           (0...3_600_000).contains(recognitionMilliseconds),
           (recognitionMilliseconds...3_600_000).contains(sequentialMilliseconds) {
            Self.append(recognitionMilliseconds,to:&recognitionStopToResult)
            Self.append(sequentialMilliseconds,to:&sequentialStopToResult)
        }
    }

    private static func append(_ value:Int,to list:inout [Int]) {
        list.append(value)
        if list.count>40 { list.removeFirst() }
    }
    mutating func recordFailure() { failed = min(10_000, failed + 1) }
    mutating func recordBusySkip() { busySkipped = min(10_000, busySkipped + 1) }
    var p50: Int? { percentile(values,0.5) }
    var p95: Int? { percentile(values,0.95) }
    var recognitionP50: Int? { percentile(recognitionStopToResult,0.5) }
    var recognitionP95: Int? { percentile(recognitionStopToResult,0.95) }
    var sequentialP50: Int? { percentile(sequentialStopToResult,0.5) }
    var sequentialP95: Int? { percentile(sequentialStopToResult,0.95) }
    private func percentile(_ values:[Int],_ fraction: Double) -> Int? {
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
    @Published private(set) var adapterDigest: String?
    @Published private(set) var compute: String?
    private var initialThermalState: String?
    @Published private(set) var message: String?
    private var runtime: NativeW23ShadowRuntime?
    private var generation = UUID()
    private var loadTask: Task<Void,Never>?
    private var takeTask: Task<Void,Never>?

    func enable(folder: URL, compute:NativeAcousticParitySuite.Compute = .cpu) {
        guard !loading, !enabled, !busy else { return }
        let token = UUID()
        generation = token
        loading = true
        message = nil
        timings = NativeW23ShadowTimings()
        initialThermalState = NativeAcousticParitySuite.thermalState()
        loadTask = Task { @MainActor in
            do {
                let loaded = try await NativeW23ShadowRuntime.open(folder: folder,compute:compute)
                guard !Task.isCancelled, generation == token else { return }
                runtime = loaded
                adapterDigest = loaded.adapterDigest
                self.compute = loaded.compute.rawValue
                enabled = true
            } catch {
                guard !Task.isCancelled, generation == token else { return }
                message = (error as? NativeAcousticParitySuite.Failure)?.localizedDescription ?? "Could not load the matching local W23 package."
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
        adapterDigest = nil
        compute = nil
        initialThermalState = nil
        message = nil
    }

    func submit(take: NativePreparedPronunciationTake, item: LessonItem, stoppedAt: TimeInterval?) {
        guard enabled, let runtime else { return }
        guard takeTask == nil else { timings.recordBusySkip(); return }
        let token = generation
        let recognitionAt = ProcessInfo.processInfo.systemUptime
        latestDraft = nil
        busy = true
        // Share the already prepared PCM value. No extra conversion or file read.
        takeTask = Task(priority: .utility) { @MainActor in
            defer { busy = false; takeTask = nil }
            do {
                let measurement = try await runtime.measure(take.pcm16,item:item)
                guard !Task.isCancelled, generation == token, enabled else { return }
                let finishedAt = ProcessInfo.processInfo.systemUptime
                let recognition = stoppedAt.map { Int((max(0,recognitionAt-$0)*1000).rounded()) }
                let sequential = stoppedAt.map { Int((max(0,finishedAt-$0)*1000).rounded()) }
                timings.record(milliseconds:measurement.milliseconds,draftAvailable:measurement.draft != nil,
                               recognitionMilliseconds:recognition,sequentialMilliseconds:sequential)
                latestDraft = measurement.draft
            } catch {
                guard !Task.isCancelled, generation == token, enabled else { return }
                timings.recordFailure()
            }
        }
    }

    /// Explicit aggregate-only share action. Never includes the latest word,
    /// phone values, audio, transcript, learner history or a score.
    var aggregateReceipt: String? {
        guard enabled, let adapterDigest, let compute, let initialThermalState else { return nil }
        struct Receipt: Encodable {
            let status = "W23_REAL_TAKE_DEVELOPMENT_TIMINGS_ONLY"
            let adapterSHA256: String
            let compute: String
            let runtime: String
            let operatingSystem: String
            let initialThermalState: String
            let finalThermalState: String
            let timing: NativeW23ShadowTimings
            let productionEnabled = false
        }
        let receipt = Receipt(adapterSHA256:adapterDigest,compute:compute,
            runtime:NativeAcousticParitySuite.runtime,
            operatingSystem:ProcessInfo.processInfo.operatingSystemVersionString,
            initialThermalState:initialThermalState,finalThermalState:NativeAcousticParitySuite.thermalState(),
            timing:timings)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        return (try? encoder.encode(receipt)).map { String(decoding:$0,as:UTF8.self) }
    }
}

struct NativeW23ShadowScreen: View {
    @ObservedObject var controller: NativeW23ShadowController
    @State private var choosing = false
    @State private var compute: NativeAcousticParitySuite.Compute = .cpu
    @State private var selectionError: String?

    var body: some View {
        Form {
            Section("Private development comparison") {
                Text("If enabled, the next normal Speak recordings are also evaluated locally by the experimental acoustic model after recognition feedback. Only timing, success counts and the latest optional uncalibrated draft evidence are retained in memory. No grade changes, audio retention or upload. Use only your own consenting practice takes.")
                    .font(.footnote).foregroundStyle(.secondary)
                if !controller.enabled && !controller.loading {
                    Picker("Compute",selection:$compute) {
                        Text("CPU only").tag(NativeAcousticParitySuite.Compute.cpu)
                        Text("All available units").tag(NativeAcousticParitySuite.Compute.all)
                    }
                    Button("Choose model folder and enable") { choosing = true }
                        .disabled(controller.busy)
                    Text("Choose the prepared W23 folder. The local receipt identifies the candidate automatically.")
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
                    LabeledContent("Completed", value: String(controller.timings.completed))
                    LabeledContent("Draft evidence available", value: "\(controller.timings.draftAvailable)/\(controller.timings.completed)")
                    LabeledContent("Compute",value:controller.compute ?? "—")
                    LabeledContent("Failed", value: String(controller.timings.failed))
                    LabeledContent("Skipped while busy", value: String(controller.timings.busySkipped))
                    LabeledContent("Acoustic total p50 / p95", value: milliseconds(controller.timings.p50)+" / "+milliseconds(controller.timings.p95))
                    LabeledContent("Recognition from Stop p50 / p95", value: milliseconds(controller.timings.recognitionP50)+" / "+milliseconds(controller.timings.recognitionP95))
                    LabeledContent("Sequential from Stop p50 / p95", value: milliseconds(controller.timings.sequentialP50)+" / "+milliseconds(controller.timings.sequentialP95))
                    Text("Acoustic total includes alignment. Sequential time includes normal recognition first; this is not parallel hybrid latency. Percentiles use the latest 40 completed takes.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let receipt = controller.aggregateReceipt {
                        ShareLink(item:receipt) { Label("Share timing receipt",systemImage:"square.and.arrow.up") }
                    }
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
                controller.enable(folder: folder,compute:compute)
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
