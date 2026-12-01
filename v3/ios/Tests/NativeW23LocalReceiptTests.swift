#if DEBUG
import XCTest
@testable import PathToPolish

final class NativeW23LocalReceiptTests: XCTestCase {
    func testReceiptAutoIdentityRequiresNativeWitnessAndDisabledProduction() throws {
        let baseline:[String:Any] = ["status":"W23_LOCAL_PRODUCT_CANDIDATE_PREPARED",
            "source_commit":String(repeating:"a",count:40),
            "adapter_sha256":String(repeating:"b",count:64),"classes":46,
            "package_bytes":369050763,"conversion_probes":19,"native_public_pcm_probes":13,
            "native_max_abs_delta":0.001,"native_warm_median_ms":150,
            "draft_target_sha256":String(repeating:"c",count:64),"native_reviewed_targets":0,
            "production_enabled":false]
        func bytes(_ value:[String:Any]) throws -> Data { try JSONSerialization.data(withJSONObject:value) }
        XCTAssertEqual(try NativeW23LocalReceipt.validated(bytes(baseline)).adapter_sha256,String(repeating:"b",count:64))
        for (key,value) in [("native_public_pcm_probes",12),("production_enabled",true),
                            ("adapter_sha256","bogus"),("native_reviewed_targets",1),
                            ("package_bytes",0)] as [(String,Any)] {
            var changed=baseline
            changed[key]=value
            XCTAssertThrowsError(try NativeW23LocalReceipt.validated(bytes(changed)),key)
        }
    }
}
#endif
