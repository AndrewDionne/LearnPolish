import Foundation

@main struct NativeW23ParityProbe {
    static func main() async throws {
        guard CommandLine.arguments.count == 4,
              let compute = NativeAcousticParitySuite.Compute(rawValue: CommandLine.arguments[3]) else {
            throw NativeAcousticParitySuite.Failure("Expected model folder, adapter digest and cpu/all")
        }
        let folder = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let receipt = try await NativeW23ParitySuite().run(folder:folder,
            digest:CommandLine.arguments[2],compute:compute)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys,.withoutEscapingSlashes]
        print(String(decoding:try encoder.encode(receipt),as:UTF8.self))
    }
}
