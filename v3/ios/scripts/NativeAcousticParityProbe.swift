import CoreML
import Foundation

/// Desktop witness of the actual native iOS research sources. Public original
/// lesson PCM only; the temporary model and fixtures never enter the app.
@main struct NativeAcousticParityProbe {
    struct Input: Decodable {
        let schema: Int
        let model_revision: String
        let fixtures: [Fixture]
    }
    struct Fixture: Decodable {
        let name: String
        let pcm16: [Int16]
        let expected: [[Double]]
    }
    struct Row: Encodable {
        let name: String
        let outputFrames: Int
        let maximumDelta: Double
        let meanDelta: Double
        let frontendMilliseconds: [Double]
        let inferenceMilliseconds: [Double]
        let comparisonMilliseconds: Double
        let selfDistance: Double
    }
    struct Receipt: Encodable {
        let status: String
        let modelRevision: String
        let compileMilliseconds: Double
        let loadMilliseconds: Double
        let rows: [Row]
    }

    static func main() async throws {
        guard CommandLine.arguments.count == 3 else {
            throw Failure("Expected compiled-source model package and ephemeral public fixture path")
        }
        let package = URL(fileURLWithPath: CommandLine.arguments[1])
        let fixtureURL = URL(fileURLWithPath: CommandLine.arguments[2])
        let bytes = try Data(contentsOf: fixtureURL)
        guard bytes.count <= 20_000_000 else { throw Failure("Fixture too large") }
        let input = try JSONDecoder().decode(Input.self, from: bytes)
        guard input.schema == 1, input.model_revision == NativeAcousticEncoder.revision,
              (1...32).contains(input.fixtures.count),
              Set(input.fixtures.map(\.name)).count == input.fixtures.count else {
            throw Failure("Fixture identity mismatch")
        }
        let began = ProcessInfo.processInfo.systemUptime
        let compiled = try await MLModel.compileModel(at: package)
        defer { try? FileManager.default.removeItem(at: compiled) }
        let compiledAt = ProcessInfo.processInfo.systemUptime
        let encoder = try NativeAcousticEncoder(compiledModelURL: compiled, computeUnits: .cpuOnly)
        let loadedAt = ProcessInfo.processInfo.systemUptime
        var rows: [Row] = []
        for fixture in input.fixtures {
            guard (400...160_000).contains(fixture.pcm16.count),
                  (1...250).contains(fixture.expected.count),
                  fixture.expected.allSatisfy({ $0.count == 37 && $0.allSatisfy(\.isFinite) }) else {
                throw Failure("Invalid public reference shape")
            }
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
                    for (o, e) in zip(observed, expected) {
                        let delta = abs(o-e)
                        maximum = max(maximum, delta)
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
        }
        let receipt = Receipt(status: "NATIVE_MACOS_PUBLIC_PCM_PARITY_PASS",
            modelRevision: input.model_revision,
            compileMilliseconds: (compiledAt-began)*1000,
            loadMilliseconds: (loadedAt-compiledAt)*1000,
            rows: rows)
        let json = JSONEncoder()
        json.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        print(String(decoding: try json.encode(receipt), as: UTF8.self))
    }

    struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}
