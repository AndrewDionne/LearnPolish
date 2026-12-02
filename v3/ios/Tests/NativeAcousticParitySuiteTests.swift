#if DEBUG
import XCTest
@testable import PathToPolish

final class NativeAcousticParitySuiteTests: XCTestCase {
    private func fixture(name: String) -> [String: Any] {
        // 1,600 samples = eight snip-edges frontend frames = two outputs.
        ["name":name,"pcm16":Array(repeating:0,count:1600),
         "expected":Array(repeating:Array(repeating: -log(37.0),count:37),count:2)]
    }

    private func document(_ fixtures: [[String:Any]], revision: String = NativeAcousticEncoder.revision) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["schema":1,"model_revision":revision,"fixtures":fixtures])
    }

    func testExactReferenceInventoryAndFrameShapeRequiredBeforeModelCompilation() throws {
        let fixtures = NativeAcousticParitySuite.names.sorted().map { fixture(name:$0) }
        XCTAssertEqual(try NativeAcousticParitySuite.validatedInput(document(fixtures)).fixtures.count,13)
        XCTAssertThrowsError(try NativeAcousticParitySuite.validatedInput(document(Array(fixtures.dropLast()))))
        XCTAssertThrowsError(try NativeAcousticParitySuite.validatedInput(document(Array(fixtures.dropLast())+[fixtures[0]])))
        XCTAssertThrowsError(try NativeAcousticParitySuite.validatedInput(document(fixtures,revision:"other")))
        var wrongShape = fixtures
        wrongShape[0]["expected"] = [Array(repeating:-log(37.0),count:37)]
        XCTAssertThrowsError(try NativeAcousticParitySuite.validatedInput(document(wrongShape)))
        var unnormalized = fixtures
        unnormalized[0]["expected"] = Array(repeating:Array(repeating:0.0,count:37),count:2)
        XCTAssertThrowsError(try NativeAcousticParitySuite.validatedInput(document(unnormalized)))
    }
}
#endif
