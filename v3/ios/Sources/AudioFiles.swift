import Foundation

enum AudioFiles {
    /// Generated folder is a blue Xcode folder reference. Reject malformed,
    /// absolute or remote paths; never fetch or synthesize missing audio.
    static func referenceURL(for path: String, bundle: Bundle = .main) -> URL? {
        guard path.hasPrefix("generated/audio/"), !path.contains(".."),
              let clean = path.removingPercentEncoding,
              !clean.split(separator: "/").contains(where: { $0 == ".." }) else {
            return nil
        }
        let relative = String(clean.dropFirst("generated/".count))
        let resource = bundle.bundleURL.appendingPathComponent("generated", isDirectory: true)
            .appendingPathComponent(relative)
        guard FileManager.default.fileExists(atPath: resource.path) else { return nil }
        return resource
    }
}

