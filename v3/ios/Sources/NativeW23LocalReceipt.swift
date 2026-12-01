#if DEBUG
import Foundation

/// Local preparation receipt: consistency checks, NOT a signed attestation
/// or evidence of learner accuracy. No model is downloaded or enabled here.
struct NativeW23LocalReceipt: Decodable {
    let status: String
    let source_commit: String
    let adapter_sha256: String
    let classes: Int
    let package_bytes: Int
    let conversion_probes: Int
    let native_public_pcm_probes: Int
    let native_max_abs_delta: Double
    let native_warm_median_ms: Double
    let draft_target_sha256: String?
    let native_reviewed_targets: Int?
    let production_enabled: Bool

    static func bounded(_ path:URL, maximum:Int) throws -> Data {
        let info = try path.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, (1...maximum).contains(size) else {
            throw NativeAcousticParitySuite.Failure("Invalid or oversized local candidate file.")
        }
        let data = try Data(contentsOf:path)
        guard (1...maximum).contains(data.count) else {
            throw NativeAcousticParitySuite.Failure("Invalid local candidate file size.")
        }
        return data
    }

    static func read(folder:URL) throws -> Self {
        let path = folder.appendingPathComponent("receipt.json")
        guard FileManager.default.fileExists(atPath:path.path) else {
            throw NativeAcousticParitySuite.Failure("Select the prepared W23 folder containing receipt.json.")
        }
        return try validated(bounded(path,maximum:16_384))
    }

    static func validated(_ bytes:Data) throws -> Self {
        func hex(_ value:String,_ count:Int) -> Bool {
            value.utf8.count == count && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        guard (1...16_384).contains(bytes.count),
              let receipt = try? JSONDecoder().decode(Self.self,from:bytes),
              receipt.status == "W23_LOCAL_PRODUCT_CANDIDATE_PREPARED",
              hex(receipt.source_commit,40), hex(receipt.adapter_sha256,64),
              (3...128).contains(receipt.classes), (1...800_000_000).contains(receipt.package_bytes),
              (13...100).contains(receipt.conversion_probes), receipt.native_public_pcm_probes == 13,
              receipt.native_max_abs_delta.isFinite, receipt.native_max_abs_delta >= 0,
              receipt.native_warm_median_ms.isFinite, receipt.native_warm_median_ms >= 0,
              !receipt.production_enabled,
              (receipt.draft_target_sha256 == nil && receipt.native_reviewed_targets == nil) ||
                (receipt.draft_target_sha256.map { hex($0,64) } == true && receipt.native_reviewed_targets == 0)
        else { throw NativeAcousticParitySuite.Failure("Receipt is incomplete or not a verified development candidate.") }
        return receipt
    }
}
#endif
