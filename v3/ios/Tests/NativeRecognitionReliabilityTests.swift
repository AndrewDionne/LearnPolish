import XCTest
@testable import PathToPolish

final class NativeRecognitionReliabilityTests: XCTestCase {
    private func segment(_ text: String, log: Float = -0.2,
                         compression: Float = 1, silence: Float = 0.1)
        -> NativeRecognitionReliability.Segment {
        .init(text: text, averageLogProbability: log, compressionRatio: compression,
              noSpeechProbability: silence)
    }

    private func review(_ segments: [NativeRecognitionReliability.Segment],
                        reference: String = "tak") -> NativeSpeechFeedback {
        NativeRecognitionReliability.assess(reference: reference, sourceSegments: [reference],
            segments: segments, logProbabilityThreshold: -1, compressionThreshold: 2.4,
            noSpeechThreshold: 0.6)
    }

    private func assertInconclusive(_ result: NativeSpeechFeedback,
                                   file: StaticString = #filePath, line: UInt = #line) {
        guard case .inconclusive = result else {
            return XCTFail("Unreliable recognition must not generate a score", file: file, line: line)
        }
    }

    func testReliableExactAndDifferentWordsStillUseTextMatch() {
        XCTAssertEqual(review([segment("Tak.")]), .onDeviceRecognition(score: 100,
            parts: [.init(polish: "tak", hint: .close)]))
        guard case .onDeviceRecognition(let score, _) = review([segment("nie")]) else {
            return XCTFail("Reliable different word should remain a recognition comparison")
        }
        XCTAssertEqual(score, 0)
    }

    func testPerfectTranscriptWithUnreliableDiagnosticsNeverScores() {
        assertInconclusive(review([segment("tak", log: -1.01)]))
        assertInconclusive(review([segment("tak", compression: 2.41)]))
        assertInconclusive(review([segment("tak", silence: 0.61)]))
        assertInconclusive(review([segment("tak", log: .nan)]))
        assertInconclusive(review([segment("tak", compression: .infinity)]))
        assertInconclusive(review([segment("tak", silence: -1)]))
        assertInconclusive(review([segment("tak", log: 0.1)]))
        assertInconclusive(review([]))
        assertInconclusive(review([segment("...")]))
    }

    func testDoNotDiscardUnreliableLexicalSegmentToImproveMatch() {
        assertInconclusive(review([segment("tak"), segment("nie", log: -2)]))
        XCTAssertEqual(review([segment("tak"), segment(".")]),
            .onDeviceRecognition(score: 100, parts: [.init(polish: "tak", hint: .close)]))
    }

    func testThresholdEqualityAndDisabledThresholds() {
        XCTAssertEqual(review([segment("tak", log: -1, compression: 2.4, silence: 0.6)]),
            .onDeviceRecognition(score: 100, parts: [.init(polish: "tak", hint: .close)]))
        let feedback = NativeRecognitionReliability.assess(reference: "tak",
            sourceSegments: ["tak"], segments: [segment("tak", log: -2)],
            logProbabilityThreshold: nil, compressionThreshold: nil, noSpeechThreshold: nil)
        XCTAssertEqual(feedback, .onDeviceRecognition(score: 100,
            parts: [.init(polish: "tak", hint: .close)]))
    }
}
