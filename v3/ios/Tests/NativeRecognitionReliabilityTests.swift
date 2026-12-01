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
                        reference: String = "tak", recognized: String? = nil) -> NativeSpeechFeedback {
        NativeRecognitionReliability.assess(reference: reference, sourceSegments: [reference],
            recognized: recognized ?? segments.map(\.text).joined(separator: " "),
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
            sourceSegments: ["tak"], recognized: "tak", segments: [segment("tak", log: -2)],
            logProbabilityThreshold: nil, compressionThreshold: nil, noSpeechThreshold: nil)
        XCTAssertEqual(feedback, .onDeviceRecognition(score: 100,
            parts: [.init(polish: "tak", hint: .close)]))
    }
    func testWhisperSegmentControlTokensCannotBecomePronunciationErrors() {
        let contaminated = "<|startoftranscript|><|pl|><|transcribe|><|0.00|>Tak.<|0.80|><|endoftext|>"
        // Reproduces the old failure: a correct Polish word is buried in
        // nonlexical decoder formatting and receives a very low match.
        guard case .onDeviceRecognition(let oldScore, _) =
            NativePronunciationTextAlignment.assess(reference:"tak",
                recognized:contaminated,sourceSegments:["tak"]) else {
            return XCTFail("Expected reproduction of previous direct segment comparison")
        }
        XCTAssertLessThan(oldScore, 15)
        assertInconclusive(review([segment(contaminated)],recognized:"Tak."))
        XCTAssertEqual(review([segment("Tak.")],recognized:"Tak."),
            .onDeviceRecognition(score:100,parts:[.init(polish:"tak",hint:.close)]))
    }

    func testFullUtteranceCannotSilentlyDisagreeWithConfidenceSegments() {
        assertInconclusive(review([segment("nie")],recognized:"tak"))
        assertInconclusive(review([segment("tak"),segment("nie")],recognized:"tak"))
        assertInconclusive(review([segment("tak")],recognized:"<|pl|>tak"))
        assertInconclusive(review([segment("tak",log:-2)],recognized:"tak"))
        XCTAssertEqual(review([segment(" Dzień"),segment(" dobry.")],
            reference:"Dzień dobry",recognized:"Dzień dobry."),
            .onDeviceRecognition(score:100,parts:[.init(polish:"Dzień dobry",hint:.close)]))
    }

}
