import Foundation

/// Same public PCM parity suite as the DEBUG physical iPhone benchmark.
/// No microphone, app state, private data or learner grading.
@main struct NativeAcousticParityProbe {
    static func main() async throws {
        guard CommandLine.arguments.count == 3 else {
            throw NativeAcousticParitySuite.Failure("Expected model folder and cpu/all compute mode")
        }
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        guard let compute = NativeAcousticParitySuite.Compute(rawValue: CommandLine.arguments[2]) else {
            throw NativeAcousticParitySuite.Failure("Unknown compute mode")
        }
        let receipt = try await NativeAcousticParitySuite().run(folder: folder, compute: compute)
        let json = JSONEncoder()
        json.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        print(String(decoding: try json.encode(receipt), as: UTF8.self))
    }
}
