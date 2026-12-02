import XCTest
@testable import PathToPolish

/// Mechanical synthetic fixtures only. They do not certify actual Polish
/// phonetics, tokenizer provenance or a production calibration receipt.
final class NativeAcousticTargetTests: XCTestCase {
    private let digest = String(repeating: "a", count: 64)
    private var item: LessonItem {
        LessonItem(id: "fixture:1", polish: "ab c", english: "fixture",
                   pronunciation: nil, audio: nil, soundGroupId: nil, soundFocus: nil,
                   referenceReview: nil, comprehension: nil,
                   pronunciationSegments: .init(method: "fixture", segments: ["a","b"," ","c"]))
    }
    private func vocab() throws -> NativeAcousticVocabulary {
        try XCTUnwrap(.init(modelRevision: "fixture", tokenizerDigest: digest,
                            tokens: ["blank":0,"x":1,"y":2,"unknown":3,"z":4],
                            blank: 0, excluded: [3]))
    }
    private func variant(_ token: String = "x") -> NativeAcousticTarget.Variant {
        .init(phones: [.init(token: token, segments: [0,1]),
                       .init(token: "y", segments: [3])], stressed_segments: [0])
    }
    private func target(status: String = "native_reviewed",
                        text: String = "ab c", receipt: String? = "synthetic",
                        variants: [NativeAcousticTarget.Variant]? = nil) -> NativeAcousticTarget {
        .init(source_id: item.id, polish: text, segments: ["a","b"," ","c"],
              review_status: status, review_receipt: receipt, variants: variants ?? [variant()])
    }

    func testBindingRequiresEveryVariantAndExactSourceIdentity() throws {
        let v = try vocab()
        XCTAssertNotNil(NativeBoundAcousticTarget.bind(target(), to: item, vocabulary: v))
        XCTAssertNil(NativeBoundAcousticTarget.bind(target(status: "draft"), to: item, vocabulary: v))
        XCTAssertNil(NativeBoundAcousticTarget.bind(target(text: "Ab c"), to: item, vocabulary: v))
        XCTAssertNil(NativeBoundAcousticTarget.bind(target(receipt: nil), to: item, vocabulary: v))
        XCTAssertNil(NativeBoundAcousticTarget.bind(target(variants: [variant(),variant("missing")]), to: item, vocabulary: v))
        XCTAssertNil(NativeBoundAcousticTarget.bind(target(variants: [variant("unknown")]), to: item, vocabulary: v))
        XCTAssertNil(NativeBoundAcousticTarget.bind(target(variants: [variant(),variant()]), to: item, vocabulary: v))
    }

    func testInvalidSegmentMappingCannotBeColored() throws {
        let v = try vocab()
        for indices in [[0], [0,2], [0,1,2], [0,1,100], [-1,0], [1,0]] {
            let invalid = NativeAcousticTarget.Variant(
                phones: [.init(token: "x", segments: indices), .init(token: "y", segments: [3])],
                stressed_segments: [])
            XCTAssertNil(NativeBoundAcousticTarget.bind(target(variants: [invalid]), to: item, vocabulary: v))
        }
        let badStress = NativeAcousticTarget.Variant(phones: variant().phones, stressed_segments: [2])
        XCTAssertNil(NativeBoundAcousticTarget.bind(target(variants: [badStress]), to: item, vocabulary: v))
    }

    func testAcceptedAlternativesAndSharedPhonePreserveOccurrenceIdentity() throws {
        let t = try XCTUnwrap(NativeBoundAcousticTarget.bind(
            target(variants: [variant(),variant("z")]), to: item, vocabulary: vocab()))
        let frames = [[0.05,0.65,0.05,0.05,0.20],
                      [0.80,0.05,0.05,0.05,0.05],
                      [0.05,0.05,0.80,0.05,0.05]].map { $0.map { log($0) } }
        let result = try XCTUnwrap(NativeSourceAcousticEvidence.evaluate(
            target: t, frames: frames, modelRevision: "fixture", tokenizerDigest: digest))
        XCTAssertEqual(result.sourceID, item.id)
        XCTAssertEqual(result.variants.map(\.variantIndex), [0,1])
        XCTAssertEqual(result.variants[0].phoneIndicesBySegment, [[0],[0],[],[1]])
        XCTAssertEqual(result.variants[0].sequence.phones.count, 2)
        XCTAssertGreaterThan(result.variants[0].sequence.sequenceLogProbability,
                             result.variants[1].sequence.sequenceLogProbability)
        XCTAssertNil(NativeSourceAcousticEvidence.evaluate(
            target: t, frames: frames, modelRevision: "wrong", tokenizerDigest: digest))
        XCTAssertNil(NativeSourceAcousticEvidence.evaluate(
            target: t, frames: frames, modelRevision: "fixture", tokenizerDigest: String(repeating:"b",count:64)))
    }

    func testVocabularyCannotInferTokenOrderingOrAcceptDuplicateIDs() {
        XCTAssertNil(NativeAcousticVocabulary(modelRevision: "fixture", tokenizerDigest: digest,
            tokens: ["blank":0,"x":1,"y":1], blank: 0, excluded: []))
        XCTAssertNil(NativeAcousticVocabulary(modelRevision: "fixture", tokenizerDigest: "unverified",
            tokens: ["blank":0,"x":1,"y":2], blank: 0, excluded: []))
    }
}
