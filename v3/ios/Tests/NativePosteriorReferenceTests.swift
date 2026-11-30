import XCTest
@testable import PathToPolish

final class NativePosteriorReferenceTests: XCTestCase {
    private func reference(_ rows: [[Double]], revision: String = "fixture",
                           frontend: String = "raw", blank: Int = 0) throws -> NativePosteriorReference {
        try XCTUnwrap(NativePosteriorReference(modelRevision: revision, frontendID: frontend,
            logProbabilities: rows.map { $0.map { log($0) } }, blank: blank))
    }

    func testExactIdentityAndTempoParity() throws {
        let a = [0.05,0.9,0.05], b = [0.05,0.05,0.9]
        let original = try reference([a,b])
        let stretched = try reference([a,a,b])
        let reversed = try reference([b,a])
        XCTAssertEqual(try XCTUnwrap(original.distance(to: original)),0,accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(original.distance(to: stretched)),0.05,accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(stretched.distance(to: original)),0.05,accuracy: 1e-12)
        XCTAssertGreaterThan(try XCTUnwrap(original.distance(to: reversed)),0.05)
    }

    func testBlankFramesDoNotGiveFalsePerfectSimilarity() throws {
        let silence = [0.99,0.005,0.005], speech = [0.05,0.9,0.05]
        let empty = try reference([silence])
        let original = try reference([speech])
        let padded = try reference([silence,speech,silence])
        XCTAssertEqual(empty.speechFrameCount,0)
        XCTAssertNil(empty.distance(to: original))
        XCTAssertNil(empty.distance(to: empty))
        XCTAssertEqual(try XCTUnwrap(original.distance(to: padded)),0,accuracy: 1e-12)
    }

    func testDifferentModelFrontendAndClassIDsAbstain() throws {
        let rows = [[0.05,0.9,0.05]]
        let original = try reference(rows)
        XCTAssertNil(try original.distance(to: reference(rows,revision: "other")))
        XCTAssertNil(try original.distance(to: reference(rows,frontend: "normalized")))
        XCTAssertNil(try original.distance(to: reference(rows,blank: 2)))
        XCTAssertNil(try original.distance(to: reference([[0.05,0.8,0.1,0.05]])))
    }

    func testInvalidMatrixAndResourceBoundsRejected() {
        for rows: [[Double]] in [[],[[0,0,0]],[[.nan,-2,-2]],
                                 [[-1,-1,-1],[-1,-1]],
                                 Array(repeating: [log(0.1),log(0.8),log(0.1)], count: 251)] {
            XCTAssertNil(NativePosteriorReference(modelRevision: "fixture", frontendID: "raw",
                                                  logProbabilities: rows))
        }
    }
}
