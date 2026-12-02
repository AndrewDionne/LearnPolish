#if DEBUG || PTP_RESEARCH_CLI
import CoreML
import Foundation

/// Shared physical-device and desktop research witness. Uses exact public PCM
/// and original PyTorch frame outputs, not microphone audio or learner grades.
/// The supplied fixture is a local research input, not a signed attestation.
actor NativeAcousticParitySuite {
    static let names: Set<String> = ["tak","nie","dzień dobry","dziękuję","proszę",
        "przepraszam","sto","sześć","siedem","cztery","pięć","lublin","łotwa"]

    enum Compute: String, CaseIterable, Sendable {
        case cpu, all
        var units: MLComputeUnits { self == .cpu ? .cpuOnly : .all }
    }

    struct Input: Decodable, Sendable {
        let schema: Int
        let model_revision: String
        let fixtures: [Fixture]
    }
    struct Fixture: Decodable, Sendable {
        let name: String
        let pcm16: [Int16]
        let expected: [[Double]]
    }
    struct Row: Encodable, Sendable {
        let name: String
        let outputFrames: Int
        let maximumDelta: Double
        let meanDelta: Double
        let frontendMilliseconds: [Double]
        let inferenceMilliseconds: [Double]
        let comparisonMilliseconds: Double
        let selfDistance: Double
    }
    struct Receipt: Encodable, Sendable {
        let status: String
        let modelRevision: String
        let compute: String
        let runtime: String
        let operatingSystem: String
        let build: String
        let initialThermalState: String
        let finalThermalState: String
        let compileMilliseconds: Double
        let loadMilliseconds: Double
        let rows: [Row]
    }

    struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    func run(folder: URL, compute: Compute,
             progress: @Sendable (Int, Int) async -> Void = { _,_ in }) async throws -> Receipt {
        let package = folder.appendingPathComponent("WhistleResearch.mlpackage", isDirectory: true)
        let fixtureURL = folder.appendingPathComponent("native-public-fixtures.json")
        let values = try fixtureURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, (1...20_000_000).contains(size) else {
            throw Failure("The public reference fixture is absent or outside its size limit.")
        }
        let bytes = try Data(contentsOf: fixtureURL)
        guard bytes.count <= 20_000_000 else { throw Failure("Fixture too large") }
        let input = try Self.validatedInput(bytes)
        // Reject unrelated, oversized or linked package contents before Core ML
        // compilation. This validates bounds, not a cryptographic signature.
        try Self.checkPackage(package)
        let initialThermalState = Self.thermalState()
        try Task.checkCancellation()
        let began = ProcessInfo.processInfo.systemUptime
        let compiled = try await MLModel.compileModel(at: package)
        defer { try? FileManager.default.removeItem(at: compiled) }
        try Task.checkCancellation()
        let compiledAt = ProcessInfo.processInfo.systemUptime
        let encoder = try NativeAcousticEncoder(compiledModelURL: compiled, computeUnits: compute.units)
        let loadedAt = ProcessInfo.processInfo.systemUptime
        var rows: [Row] = []
        for fixture in input.fixtures {
            try Task.checkCancellation()
            var maximum = 0.0, sum = 0.0, count = 0
            var frontend = [Double](), inference = [Double]()
            for _ in 0..<2 {
                let output = try await encoder.evaluate(pcm16: fixture.pcm16)
                guard output.logProbabilities.count == fixture.expected.count else {
                    throw Failure("Native output frame mismatch: \(fixture.name)")
                }
                frontend.append(output.frontendMilliseconds)
                inference.append(output.inferenceMilliseconds)
                for (observed, expected) in zip(output.logProbabilities, fixture.expected) {
                    for (o,e) in zip(observed,expected) {
                        let delta = abs(o-e)
                        maximum = max(maximum,delta)
                        sum += delta
                        count += 1
                        guard o.isFinite, delta <= 0.02 + 0.002*abs(e) else {
                            throw Failure("Native numerical parity mismatch: \(fixture.name), delta=\(delta)")
                        }
                    }
                }
            }
            let reference = try await encoder.prepareReference(pcm16: fixture.pcm16)
            let comparison = try await encoder.compare(pcm16: fixture.pcm16, with: reference)
            guard let selfDistance = comparison.distance, selfDistance.isFinite,
                  selfDistance <= 0.000001 else {
                throw Failure("Native self-comparison mismatch: \(fixture.name)")
            }
            rows.append(.init(name: fixture.name, outputFrames: fixture.expected.count,
                maximumDelta: maximum, meanDelta: sum/Double(count),
                frontendMilliseconds: frontend, inferenceMilliseconds: inference,
                comparisonMilliseconds: comparison.comparisonMilliseconds,
                selfDistance: selfDistance))
            await progress(rows.count, input.fixtures.count)
        }
        try Task.checkCancellation()
        return .init(status: "NATIVE_PUBLIC_PCM_PARITY_PASS",
                     modelRevision: input.model_revision, compute: compute.rawValue,
                     runtime: Self.runtime, operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
                     build: Self.build, initialThermalState: initialThermalState,
                     finalThermalState: Self.thermalState(),
                     compileMilliseconds: (compiledAt-began)*1000,
                     loadMilliseconds: (loadedAt-compiledAt)*1000, rows: rows)
    }

    nonisolated static func validatedInput(_ bytes: Data) throws -> Input {
        guard (1...20_000_000).contains(bytes.count) else { throw Failure("Fixture too large or empty") }
        let input = try JSONDecoder().decode(Input.self, from: bytes)
        guard input.schema == 1, input.model_revision == NativeAcousticEncoder.revision,
              input.fixtures.count == names.count,
              Set(input.fixtures.map(\.name)) == names else {
            throw Failure("Expected all 13 original public reference fixtures for the pinned encoder.")
        }
        for fixture in input.fixtures {
            guard (400...160_000).contains(fixture.pcm16.count),
                  (8...998).contains(1 + (fixture.pcm16.count-400)/160),
                  fixture.expected.count == (1 + (fixture.pcm16.count-400)/160 + 3)/4,
                  fixture.expected.allSatisfy({ row in
                      row.count == 37 && row.allSatisfy { $0.isFinite && $0 <= 0.0001 } &&
                      abs(row.reduce(0.0) { $0 + exp($1) } - 1) <= 0.001
                  }) else { throw Failure("Invalid public reference shape or probabilities.") }
        }
        return input
    }

    nonisolated static var runtime: String {
        #if targetEnvironment(simulator)
        return "iOS simulator"
        #elseif os(iOS)
        return "physical iOS"
        #elseif os(macOS)
        return "macOS"
        #else
        return "other"
        #endif
    }

    nonisolated static var build: String {
        #if DEBUG
        return "DEBUG"
        #else
        return "optimized CLI"
        #endif
    }

    nonisolated static func thermalState() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }

    nonisolated static func checkPackage(_ package: URL) throws {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        let root = try package.resourceValues(forKeys: keys)
        guard root.isDirectory == true, root.isSymbolicLink != true,
              let files = FileManager.default.enumerator(at: package,
                includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _,_ in false })
        else { throw Failure("Choose the local folder containing the research model package.") }
        var total = 0
        var count = 0
        for case let file as URL in files {
            try Task.checkCancellation()
            let v = try file.resourceValues(forKeys: keys)
            count += 1
            guard count <= 128, v.isSymbolicLink != true else {
                throw Failure("Unexpected linked or excessive model package contents.")
            }
            if v.isDirectory == true { continue }
            guard v.isRegularFile == true, let size = v.fileSize, size >= 0,
                  size <= 450_000_000-total else { throw Failure("Model package size limit exceeded.") }
            total += size
        }
        guard (300_000_000...450_000_000).contains(total) else {
            throw Failure("Expected the full FP32 research package, not a compressed candidate.")
        }
    }
}
#endif
