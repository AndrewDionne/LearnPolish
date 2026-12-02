import XCTest
import CoreML
@testable import PathToPolish

final class NativeAcousticEncoderTests: XCTestCase {
    func testCandidateMetadataFailsClosed() {
        let exact = [
            "model_revision": NativeAcousticEncoder.revision,
            "cat_revision": NativeAcousticEncoder.sourceRevision,
            "weights_sha256": NativeAcousticEncoder.weightsSHA256,
            "frontend": "raw_fbank_research_only",
            "tokenizer_verified": "false",
            "learner_grade": "disabled"
        ]
        XCTAssertTrue(NativeAcousticEncoder.accepts(metadata: exact))
        for key in exact.keys {
            var changed = exact
            changed.removeValue(forKey: key)
            XCTAssertFalse(NativeAcousticEncoder.accepts(metadata: changed))
        }
        var changed = exact
        changed["learner_grade"] = "enabled"
        XCTAssertFalse(NativeAcousticEncoder.accepts(metadata: changed))
    }

    func testValidLogProbabilitiesReachNativeAlignmentKernel() throws {
        let output = try MLMultiArray(shape: [1, 3, 37], dataType: .float32)
        for t in 0..<3 {
            for c in 0..<37 {
                let preferred = t == 1 ? 0 : 4
                let p = c == preferred ? 0.9 : 0.1 / 36
                output[[0, NSNumber(value: t), NSNumber(value: c)]] = NSNumber(value: Float(log(p)))
            }
        }
        let matrix = try XCTUnwrap(NativeAcousticEncoder.validatedMatrix(output, inputFrames: 9))
        XCTAssertEqual(matrix.count, 3)
        let evidence = try XCTUnwrap(NativeCTCEvidence.evaluate(
            logProbabilities: matrix, target: [4, 4], blank: 0))
        XCTAssertEqual(evidence.phones.map(\.firstFrame), [0, 2])
        XCTAssertEqual(evidence.phones.map(\.endFrame), [1, 3])
        XCTAssertNil(NativeAcousticEncoder.validatedMatrix(output, inputFrames: 13))
        XCTAssertNil(NativeAcousticEncoder.validatedMatrix(output, inputFrames: 0))
        output[[0, 0, 0]] = NSNumber(value: Float.nan)
        XCTAssertNil(NativeAcousticEncoder.validatedMatrix(output, inputFrames: 9))
    }

    func testNonNormalizedOrWrongClassCountRejected() throws {
        let output = try MLMultiArray(shape: [1, 2, 37], dataType: .float32)
        for i in 0..<output.count { output[i] = 0 }
        XCTAssertNil(NativeAcousticEncoder.validatedMatrix(output, inputFrames: 8))
        let wrong = try MLMultiArray(shape: [1, 2, 75], dataType: .float32)
        XCTAssertNil(NativeAcousticEncoder.validatedMatrix(wrong, inputFrames: 8))
    }
}
