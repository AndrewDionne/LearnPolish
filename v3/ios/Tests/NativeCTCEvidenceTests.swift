import XCTest
@testable import PathToPolish

final class NativeCTCEvidenceTests: XCTestCase {
    private func logs(_ probabilities: [[Double]]) -> [[Double]] {
        probabilities.map { $0.map { log($0) } }
    }

    func testExactForwardProbabilityMatchesExhaustivePaths() throws {
        let probabilities = [[0.2,0.6,0.2],[0.5,0.2,0.3],[0.1,0.3,0.6]]
        let frames = logs(probabilities)
        for target in [[1],[1,2],[1,1],[2,2,2]] {
            var expected = 0.0
            for a in 0..<3 {
                for b in 0..<3 {
                    for c in 0..<3 {
                        let path = [a,b,c]
                        let collapsed = path.enumerated().compactMap { index, token -> Int? in
                            guard token != 0, index == 0 || path[index-1] != token else { return nil }
                            return token
                        }
                        if collapsed == target {
                            expected += probabilities[0][a] * probabilities[1][b] * probabilities[2][c]
                        }
                    }
                }
            }
            let result = NativeCTCEvidence.evaluate(logProbabilities: frames, target: target, blank: 0)
            if expected == 0 {
                XCTAssertNil(result)
            } else {
                let value = try XCTUnwrap(result)
                XCTAssertEqual(exp(value.sequenceLogProbability), expected, accuracy: 1e-12)
                XCTAssertEqual(value.phones.map(\.token), target)
            }
        }
    }

    func testRepeatedPhoneRequiresBlankAndRetainsTwoOccurrences() throws {
        let frames = logs([[0.05,0.90,0.05],[0.90,0.05,0.05],[0.05,0.90,0.05]])
        let result = try XCTUnwrap(NativeCTCEvidence.evaluate(logProbabilities: frames, target: [1,1], blank: 0))
        XCTAssertEqual(result.phones.map(\.firstFrame), [0,2])
        XCTAssertEqual(result.phones.map(\.endFrame), [1,3])
        XCTAssertTrue(result.phones.allSatisfy { $0.meanCompetitorMargin > 0 })
        XCTAssertNil(NativeCTCEvidence.evaluate(logProbabilities: Array(frames.prefix(2)), target: [1,1], blank: 0))
    }

    func testForcedAlignmentDoesNotConcealCompetingSound() throws {
        let frames = logs([[0.05,0.10,0.85]])
        let expected = try XCTUnwrap(NativeCTCEvidence.evaluate(logProbabilities: frames, target: [1], blank: 0))
        let alternative = try XCTUnwrap(NativeCTCEvidence.evaluate(logProbabilities: frames, target: [2], blank: 0))
        XCTAssertLessThan(expected.phones[0].meanCompetitorMargin, 0)
        XCTAssertLessThan(expected.sequenceLogProbability, alternative.sequenceLogProbability)
    }

    func testSpecialTokenExcludedFromCompetitorsAndTargets() throws {
        let frames = logs([[0.02,0.35,0.08,0.55]])
        let result = try XCTUnwrap(NativeCTCEvidence.evaluate(logProbabilities: frames, target: [1], blank: 0, excludedCompetitors: [3]))
        XCTAssertEqual(result.phones[0].meanCompetitorMargin, log(0.35 / 0.08), accuracy: 1e-12)
        XCTAssertNil(NativeCTCEvidence.evaluate(logProbabilities: frames, target: [3], blank: 0, excludedCompetitors: [3]))
    }

    func testInvalidEvidenceFailsClosed() {
        let row = logs([[0.1,0.7,0.2]])
        XCTAssertNil(NativeCTCEvidence.evaluate(logProbabilities: [], target: [1], blank: 0))
        XCTAssertNil(NativeCTCEvidence.evaluate(logProbabilities: row, target: [], blank: 0))
        XCTAssertNil(NativeCTCEvidence.evaluate(logProbabilities: row, target: [0], blank: 0))
        XCTAssertNil(NativeCTCEvidence.evaluate(logProbabilities: row, target: [3], blank: 0))
        XCTAssertNil(NativeCTCEvidence.evaluate(logProbabilities: row, target: [1], blank: 0, excludedCompetitors: [2]))
        XCTAssertNil(NativeCTCEvidence.evaluate(logProbabilities: [[0,0,0]], target: [1], blank: 0))
        XCTAssertNil(NativeCTCEvidence.evaluate(logProbabilities: [[Double.nan,0,0]], target: [1], blank: 0))
        XCTAssertNil(NativeCTCEvidence.evaluate(logProbabilities: row + [[0,0]], target: [1], blank: 0))
    }
}
