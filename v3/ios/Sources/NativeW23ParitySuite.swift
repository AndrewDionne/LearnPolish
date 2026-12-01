#if DEBUG || PTP_RESEARCH_CLI
import Foundation
import CoreML

/// Witness the actual trained W23 package through the shared native frontend,
/// not just the converted graph with precomputed Python features.
actor NativeW23ParitySuite {
    struct Input: Decodable, Sendable {
        let schema: Int
        let model_revision: String
        let adapter_sha256: String
        let classes: Int
        let production_enabled: Bool
        let fixtures: [NativeAcousticParitySuite.Fixture]
    }
    struct Row: Encodable, Sendable {
        let name: String
        let outputFrames: Int
        let maximumDelta: Double
        let meanDelta: Double
        let frontendMilliseconds: [Double]
        let inferenceMilliseconds: [Double]
    }
    struct Receipt: Encodable, Sendable {
        let status: String
        let adapterSHA256: String
        let classes: Int
        let runtime: String
        let compute: String
        let operatingSystem: String
        let initialThermalState: String
        let finalThermalState: String
        let compileMilliseconds: Double
        let loadMilliseconds: Double
        let rows: [Row]
    }

    nonisolated static func validatedInput(_ bytes: Data, digest: String) throws -> Input {
        typealias Failure = NativeAcousticParitySuite.Failure
        guard (1...20_000_000).contains(bytes.count),
              digest.utf8.count == 64,
              digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw Failure("Invalid W23 fixture size or adapter digest.")
        }
        let input = try JSONDecoder().decode(Input.self, from: bytes)
        guard input.schema == 2, !input.production_enabled,
              input.model_revision == NativeAcousticEncoder.revision,
              input.adapter_sha256 == digest, (3...128).contains(input.classes),
              input.fixtures.count == NativeAcousticParitySuite.names.count,
              Set(input.fixtures.map(\.name)) == NativeAcousticParitySuite.names else {
            throw Failure("W23 public fixtures do not match the requested adapter.")
        }
        for fixture in input.fixtures {
            guard (400...160_000).contains(fixture.pcm16.count),
                  (8...998).contains(1+(fixture.pcm16.count-400)/160),
                  fixture.expected.count == (1+(fixture.pcm16.count-400)/160+3)/4,
                  fixture.expected.allSatisfy({ row in
                      row.count == input.classes &&
                      row.allSatisfy { $0.isFinite && $0 <= 0.0001 } &&
                      abs(row.reduce(0.0) { $0+exp($1) }-1) <= 0.001
                  }) else { throw Failure("Invalid W23 fixture frames or probabilities.") }
        }
        return input
    }

    func run(folder: URL, digest: String, compute: NativeAcousticParitySuite.Compute = .cpu,
             progress: @Sendable (Int, Int) async -> Void = { _,_ in }) async throws -> Receipt {
        typealias Failure = NativeAcousticParitySuite.Failure
        let package = folder.appendingPathComponent("WhistleW23.mlpackage", isDirectory: true)
        let fixtureURL = folder.appendingPathComponent("w23-public-fixtures.json")
        let values = try fixtureURL.resourceValues(forKeys: [.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, (1...20_000_000).contains(size) else {
            throw Failure("Select the folder with the matching W23 public fixtures.")
        }
        let input = try Self.validatedInput(Data(contentsOf: fixtureURL), digest: digest)
        try NativeAcousticParitySuite.checkPackage(package)
        let thermal = NativeAcousticParitySuite.thermalState()
        try Task.checkCancellation()
        let started = ProcessInfo.processInfo.systemUptime
        let compiled = try await MLModel.compileModel(at: package)
        defer { try? FileManager.default.removeItem(at: compiled) }
        try Task.checkCancellation()
        let compiledAt = ProcessInfo.processInfo.systemUptime
        let encoder = try NativeW23AcousticEncoder(compiledModelURL: compiled,
            expectedAdapterDigest: digest, computeUnits: compute.units)
        let loadedAt = ProcessInfo.processInfo.systemUptime
        guard encoder.identity.classCount == input.classes else {
            throw Failure("W23 fixture and loaded model class counts differ.")
        }
        var rows: [Row] = []
        for fixture in input.fixtures {
            var maximum = 0.0, sum = 0.0, count = 0
            var frontend = [Double](), inference = [Double]()
            for _ in 0..<2 {
                try Task.checkCancellation()
                let result = try await encoder.evaluate(pcm16: fixture.pcm16)
                guard result.logProbabilities.count == fixture.expected.count else {
                    throw Failure("W23 native frame count mismatch: "+fixture.name)
                }
                frontend.append(result.frontendMilliseconds)
                inference.append(result.inferenceMilliseconds)
                for (observed,expected) in zip(result.logProbabilities,fixture.expected) {
                    guard observed.count == expected.count else { throw Failure("W23 class mismatch") }
                    for (o,e) in zip(observed,expected) {
                        let delta = abs(o-e)
                        guard delta.isFinite, delta <= 0.02 + 0.002*abs(e) else {
                            throw Failure("W23 native numerical parity mismatch: "+fixture.name+" delta="+String(delta))
                        }
                        maximum = max(maximum,delta)
                        sum += delta
                        count += 1
                    }
                }
            }
            rows.append(.init(name: fixture.name, outputFrames: fixture.expected.count,
                maximumDelta: maximum, meanDelta: sum/Double(count),
                frontendMilliseconds: frontend, inferenceMilliseconds: inference))
            await progress(rows.count,input.fixtures.count)
        }
        try Task.checkCancellation()
        return .init(status:"NATIVE_W23_PUBLIC_PCM_PARITY_PASS",adapterSHA256:digest,
            classes:input.classes,runtime:NativeAcousticParitySuite.runtime,compute:compute.rawValue,
            operatingSystem:ProcessInfo.processInfo.operatingSystemVersionString,
            initialThermalState:thermal,finalThermalState:NativeAcousticParitySuite.thermalState(),
            compileMilliseconds:(compiledAt-started)*1000,loadMilliseconds:(loadedAt-compiledAt)*1000,
            rows:rows)
    }
}
#endif
