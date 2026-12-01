import XCTest
@testable import PathToPolish

@MainActor final class NativePronunciationPresentationTests: XCTestCase {
    func testExactOriginalSegmentsProduceOneOverallScoreAndDistinctHints() {
        let result = NativePronunciationPresentation(
            polish: "Dzień dobry",
            feedback: .blend(score: 67, parts: [
                NativeColourPart(polish: "Dzień", hint: .close),
                NativeColourPart(polish: " ", hint: .uncertain),
                NativeColourPart(polish: "do", hint: .review),
                NativeColourPart(polish: "bry", hint: .focus)
            ]))
        XCTAssertEqual(result?.score, 67)
        XCTAssertEqual(result?.segments.map(\.polish).joined(), "Dzień dobry")
        XCTAssertEqual(result?.segments.map(\.hint),
                       [.close, .uncertain, .review, .focus])
    }

    func testNoAssessmentInconclusiveAndMismatchedWordsNeverProduceColours() {
        XCTAssertNil(NativePronunciationPresentation(
            polish: "Tak", feedback: nil))
        XCTAssertNil(NativePronunciationPresentation(
            polish: "Tak", feedback: .inconclusive("Try again.")))
        XCTAssertNil(NativePronunciationPresentation(
            polish: "Tak", feedback: .blend(score: 67, parts: [
                NativeColourPart(polish: "Nie", hint: .focus)
            ])))
        XCTAssertNil(NativePronunciationPresentation(
            polish: "Tak", feedback: .blend(score: 101, parts: [
                NativeColourPart(polish: "Tak", hint: .close)
            ])))
    }

    func testLocalFeedbackUsesOneOriginalWordAndOneRecognitionScore() {
        let result = NativePronunciationPresentation(
            polish: "Dzień dobry",
            feedback: .onDeviceRecognition(score: 78, parts: [
                NativeColourPart(polish: "Dzień", hint: .close),
                NativeColourPart(polish: " ", hint: .uncertain),
                NativeColourPart(polish: "do", hint: .review),
                NativeColourPart(polish: "bry", hint: .focus)
            ]))
        XCTAssertEqual(result?.score, 78)
        XCTAssertEqual(result?.onDevice, true)
        XCTAssertEqual(result?.segments.map(\.polish).joined(), "Dzień dobry")
    }

    func testEmptyAndCanonicallyEquivalentButByteDifferentSourcePartsRejected() {
        XCTAssertNil(NativePronunciationPresentation(polish: "Tak",
            feedback: .onDeviceRecognition(score: 100, parts: [
                .init(polish: "Ta", hint: .close), .init(polish: "", hint: .close),
                .init(polish: "k", hint: .close)
            ])))
        XCTAssertNil(NativePronunciationPresentation(polish: "\u{0105}",
            feedback: .onDeviceRecognition(score: 100, parts: [
                .init(polish: "a\u{0328}", hint: .close)
            ])))
    }

    func testSpeakContinuationExplicitlyDistinguishesMissingScoreAndRealZero() {
        let parts = [NativeColourPart(polish: "Tak", hint: .focus)]
        XCTAssertEqual(NativeSpeakCompletion.title(feedback: nil, practiceOnly: false),
                       "Continue without score")
        XCTAssertEqual(NativeSpeakCompletion.title(feedback: .inconclusive("Try again"), practiceOnly: false),
                       "Continue without score")
        XCTAssertEqual(NativeSpeakCompletion.title(feedback: .onDeviceRecognition(score: 0, parts: parts),
                                                    practiceOnly: false), "Continue")
        XCTAssertEqual(NativeSpeakCompletion.title(feedback: nil, practiceOnly: true), "Continue")
        XCTAssertFalse(NativeSpeechFeedback.inconclusive("Try again").hasScore)
        XCTAssertTrue(NativeSpeechFeedback.onDeviceRecognition(score: 0, parts: parts).hasScore)
    }

    func testRealZeroAndHundredRemainDistinctFromMissingProviderEvidence() {
        let token = [NativeColourPart(polish: "Tak", hint: .review)]
        XCTAssertEqual(NativePronunciationPresentation(
            polish: "Tak", feedback: .blend(score: 0, parts: token))?.score, 0)
        XCTAssertEqual(NativePronunciationPresentation(
            polish: "Tak", feedback: .blend(score: 100, parts: token))?.score, 100)
        XCTAssertNil(NativePronunciationPresentation(polish: "Tak", feedback: nil))
    }
}
