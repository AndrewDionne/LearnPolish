import XCTest
import CoreML
@testable import PathToPolish

final class NativeW23AdapterTests: XCTestCase {
    private let digest = String(repeating: "a", count: 64)
    private func metadata() -> [String: String] {
        ["model_revision":NativeAcousticEncoder.revision,
         "cat_revision":NativeAcousticEncoder.sourceRevision,
         "weights_sha256":NativeAcousticEncoder.weightsSHA256,
         "frontend":NativeAcousticEncoder.frontendID,
         "tokenizer_verified":"false","learner_grade":"disabled",
         "adapter_status":"W23_HIDDEN_FRAME_DEVELOPMENT_ONLY",
         "representation":"w23_hidden_frame_adapter","adapter_sha256":digest,
         "dictionary_sha256":NativeW23AdapterIdentity.dictionaryDigest,
         "human_error_labels":"false","production_enabled":"false",
         "phone_inventory_json":"[\"\",\"a\",\"ʂ\"]","class_count":"3","blank_id":"0"]
    }

    func testIndependentPhoneIdentityRejectsLegacyAndMalformedMetadata() throws {
        let exact = metadata()
        let id = try XCTUnwrap(NativeW23AdapterIdentity(metadata: exact, expectedAdapterDigest: digest))
        XCTAssertEqual(id.ids(for: ["a","ʂ","a"]), [1,2,1])
        XCTAssertNil(id.ids(for: ["sz"]))
        XCTAssertNil(id.ids(for: [""]))
        XCTAssertFalse(NativeAcousticEncoder.accepts(metadata: exact))
        XCTAssertNil(NativeW23AdapterIdentity(metadata: exact, expectedAdapterDigest: String(repeating:"b",count:64)))
        for key in exact.keys {
            var changed = exact
            changed.removeValue(forKey: key)
            XCTAssertNil(NativeW23AdapterIdentity(metadata: changed, expectedAdapterDigest: digest), key)
        }
        var changed = exact
        changed["phone_inventory_json"] = "[\"\",\"a\",\"a\"]"
        XCTAssertNil(NativeW23AdapterIdentity(metadata: changed, expectedAdapterDigest: digest))
    }

    func testValidatedAdapterFramesEnterExistingCTCWithoutScore() throws {
        let output = try MLMultiArray(shape: [1,3,3],dataType:.float32)
        for t in 0..<3 {
            for c in 0..<3 {
                output[[0,NSNumber(value:t),NSNumber(value:c)]] =
                    NSNumber(value:Float(log(c == [1,0,2][t] ? 0.9 : 0.05)))
            }
        }
        XCTAssertNil(NativeAcousticEncoder.validatedMatrix(output,inputFrames:9))
        let rows = try XCTUnwrap(NativeAcousticEncoder.validatedMatrix(output,inputFrames:9,classes:3))
        let evidence = try XCTUnwrap(NativeCTCEvidence.evaluate(logProbabilities:rows,target:[1,2],blank:0))
        XCTAssertEqual(evidence.phones.map(\.token),[1,2])
        XCTAssertNil(NativeAcousticEncoder.validatedMatrix(output,inputFrames:9,classes:4))
    }
}
