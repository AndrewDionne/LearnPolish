import XCTest
@testable import PathToPolish

/// Synthetic contract fixtures. No acoustic production calibration is
/// bundled or implied by these tests.
final class NativeResearchAcousticProjectionTests: XCTestCase {
    private let tokenizer = String(repeating: "a", count: 64)
    private let targetDigest = String(repeating: "b", count: 64)
    private let frontend = "fixture-fbank"

    private func profile(group: String = "fixture-group",
                         population: String = "representative_learner_cohort",
                         digest: String? = nil) -> NativeAcousticCalibrationProfile {
        .init(status: "ISOTONIC_RESEARCH_ONLY", production_enabled: false,
              model_revision: "fixture", tokenizer_sha256: tokenizer,
              frontend_id: frontend, target_sha256: digest ?? targetDigest,
              phone_group: group, sampling_protocol: population,
              development_support: .init(speakers: 10, words: 10, correct: 20, error: 20),
              held_out_support: .init(speakers: 10, words: 10, correct: 20, error: 20),
              bins: [.init(low: -20, high: -0.1, n: 20, correct: 0, probability: 0),
                     .init(low: 0.1, high: 20, n: 20, correct: 20, probability: 1)],
              held_out: .init(coverage: 1, false_focus_rate_all_correct: 0,
                              error_focus_rate_all_errors: 1, brier_on_covered: 0))
    }

    private func target(alternatives: Bool = true, sourceID: String = "fixture:1", first: String = "a") throws -> NativeBoundAcousticTarget {
        let item = LessonItem(id: sourceID, polish: first + "b c", english: "fixture",
                   pronunciation: nil, audio: nil, soundGroupId: nil, soundFocus: nil,
                   referenceReview: nil, comprehension: nil,
                   pronunciationSegments: .init(method: "fixture", segments: [first,"b"," ","c"]))
        let vocab = try XCTUnwrap(NativeAcousticVocabulary(
            modelRevision: "fixture", tokenizerDigest: tokenizer,
            tokens: ["blank":0,"x":1,"y":2,"unknown":3,"z":4], blank: 0, excluded: [3]))
        let variants: [NativeAcousticTarget.Variant] = (alternatives ? ["x","z"] : ["x"]).map {
            .init(phones: [.init(token: $0, segments: [0,1]), .init(token: "y", segments: [3])],
                  stressed_segments: [])
        }
        let source = NativeAcousticTarget(source_id: item.id, polish: item.polish,
            segments: [first,"b"," ","c"], review_status: "native_reviewed",
            review_receipt: "synthetic", variants: variants)
        return try XCTUnwrap(NativeBoundAcousticTarget.bind(source, to: item, vocabulary: vocab))
    }

    private func evidence(for target: NativeBoundAcousticTarget) throws -> NativeSourceAcousticEvidence {
        let frames = [[0.05,0.15,0.05,0.05,0.70],
                      [0.80,0.05,0.05,0.05,0.05],
                      [0.05,0.05,0.80,0.05,0.05]].map { $0.map { log($0) } }
        return try XCTUnwrap(NativeSourceAcousticEvidence.evaluate(
            target: target, frames: frames, modelRevision: "fixture", tokenizerDigest: tokenizer))
    }

    private func project(_ target: NativeBoundAcousticTarget,
                         profiles: [NativeAcousticCalibrationProfile],
                         groups: [String:String] = ["x":"fixture-group","y":"fixture-group","z":"fixture-group"]) throws -> NativeResearchAcousticProjection {
        try XCTUnwrap(NativeResearchAcousticProjection.make(
            target: target, evidence: evidence(for: target), frontendID: frontend,
            targetDigest: targetDigest, profiles: profiles, groupForToken: groups))
    }

    func testAlternativeDisagreementNeverBecomesDefiniteCorrection() throws {
        let result = try project(target(), profiles: [profile()])
        XCTAssertEqual(result.segments.map(\.hint), [.review,.review,.uncertain,.close])
        XCTAssertTrue(result.segments.allSatisfy { $0.focusedTokens.isEmpty })
        XCTAssertEqual(result.probabilityRange, 0.5...1)
        XCTAssertEqual(result.alignedVariantCount, 2)
    }

    func testSharedPhoneNotDoubleCountedInWholeWordProbability() throws {
        let result = try project(target(alternatives: false), profiles: [profile()])
        XCTAssertEqual(result.segments.map(\.hint), [.focus,.focus,.uncertain,.close])
        XCTAssertEqual(result.segments[0].focusedTokens, ["x"])
        XCTAssertEqual(result.segments[1].focusedTokens, ["x"])
        XCTAssertEqual(result.probabilityRange, 0.5...0.5)
    }

    func testCaseControlAndWrongDigestAndDuplicateProfilesAbstain() throws {
        for profiles in [[profile(population: "case_control")],
                         [profile(digest: String(repeating: "c", count: 64))],
                         [profile(),profile()], []] {
            let result = try project(target(), profiles: profiles)
            XCTAssertEqual(result.segments.map(\.hint), [.uncertain,.uncertain,.uncertain,.uncertain])
            XCTAssertNil(result.probabilityRange)
        }
    }

    func testUncalibratedPhoneDoesNotReceiveZero() throws {
        let result = try project(target(), profiles: [profile()], groups: ["y":"fixture-group"])
        XCTAssertEqual(result.segments.map(\.hint), [.uncertain,.uncertain,.uncertain,.close])
        XCTAssertNil(result.probabilityRange)
        XCTAssertNil(profile().probability(for: -21))
        XCTAssertNil(profile().probability(for: 21))
    }
    func testResearchFocusRequiresDistinctIntroducedWordsAndCurrentEvidence() throws {
        let a = try target(alternatives: false)
        let duplicate = try target(alternatives: false, sourceID: "fixture:duplicate")
        let b = try target(alternatives: false, sourceID: "fixture:2", first: "d")
        let c = try target(alternatives: false, sourceID: "fixture:3", first: "e")
        let future = try target(alternatives: false, sourceID: "fixture:future", first: "f")
        let targets = [a, duplicate, b, c, future]
        let pa = try project(a, profiles: [profile()])
        let pd = try project(duplicate, profiles: [profile()])
        let pb = try project(b, profiles: [profile()])
        let unresolved = try project(b, profiles: [])
        typealias Attempt = NativeResearchFocusPlanner.Attempt
        let first = Attempt(id: UUID(), order: 1, projection: pa)
        let sameWord = Attempt(id: UUID(), order: 2, projection: pd)
        let second = Attempt(id: UUID(), order: 3, projection: pb)
        let later = Attempt(id: UUID(), order: 4, projection: unresolved)
        func plan(_ attempts: [Attempt], digest: String? = nil) -> [NativeResearchFocusPlanner.Recommendation] {
            NativeResearchFocusPlanner.recommend(attempts: attempts, targets: targets,
                introducedRecordedSourceIDs: Set([a.sourceID, duplicate.sourceID, b.sourceID, c.sourceID]),
                modelRevision: "fixture", tokenizerDigest: tokenizer,
                frontendID: frontend, targetDigest: digest ?? targetDigest)
        }
        XCTAssertTrue(plan([first, sameWord]).isEmpty)
        XCTAssertTrue(plan([first, first, second]).isEmpty)
        let result = plan([first, second])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.token, "x")
        XCTAssertEqual(result.first?.supportingSourceIDs, [a.sourceID, b.sourceID])
        XCTAssertEqual(result.first?.practiceSourceIDs, [a.sourceID, b.sourceID, c.sourceID])
        XCTAssertTrue(plan([first, second, later]).isEmpty)
        XCTAssertTrue(plan([first, second], digest: String(repeating: "c", count: 64)).isEmpty)
    }
}
