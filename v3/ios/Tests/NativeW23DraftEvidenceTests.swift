import XCTest
@testable import PathToPolish

final class NativeW23DraftEvidenceTests: XCTestCase {
    private func identity() throws -> NativeW23AdapterIdentity {
        let digest = String(repeating:"a",count:64)
        return try XCTUnwrap(NativeW23AdapterIdentity(metadata:[
            "model_revision":NativeAcousticEncoder.revision,"cat_revision":NativeAcousticEncoder.sourceRevision,
            "weights_sha256":NativeAcousticEncoder.weightsSHA256,"frontend":NativeAcousticEncoder.frontendID,
            "tokenizer_verified":"false","learner_grade":"disabled",
            "adapter_status":"W23_HIDDEN_FRAME_DEVELOPMENT_ONLY","representation":"w23_hidden_frame_adapter",
            "adapter_sha256":digest,"dictionary_sha256":NativeW23AdapterIdentity.dictionaryDigest,
            "human_error_labels":"false","production_enabled":"false","phone_inventory_json":"[\"\",\"a\",\"b\"]",
            "class_count":"3","blank_id":"0"],expectedAdapterDigest:digest))
    }

    private let item = LessonItem(id:"test:1",polish:"aba",english:"test",pronunciation:nil,audio:nil,
        soundGroupId:nil,soundFocus:nil,referenceReview:nil,comprehension:nil,
        pronunciationSegments:.init(method:"test",segments:["a","ba"]))

    private func target(_ second: String = "b", status: String = "draft") -> NativeAcousticTarget {
        .init(source_id:item.id,polish:item.polish,segments:["a","ba"],review_status:status,review_receipt:nil,
            variants:[.init(phones:[.init(token:"a",segments:[0]),.init(token:second,segments:[1]),
                .init(token:"a",segments:[1])],stressed_segments:[])])
    }

    func testContinuousEvidenceRemainsDraftAndSourceBound() throws {
        let id = try identity()
        let frames = [1,2,1].map { preferred in
            (0..<3).map { log($0 == preferred ? 0.9 : 0.05) }
        }
        let evidence = try XCTUnwrap(NativeW23DraftEvidence.evaluate(target:target(),item:item,identity:id,frames:frames))
        XCTAssertEqual(evidence.segments,["a","ba"])
        XCTAssertEqual(evidence.variants.first?.phones.map(\.token),["a","b","a"])
        XCTAssertEqual(evidence.variants.first?.segmentMeanMargins.count,2)
        XCTAssertNil(NativeW23DraftEvidence.evaluate(target:target("unknown"),item:item,identity:id,frames:frames))
        XCTAssertNil(NativeW23DraftEvidence.evaluate(target:target(status:"native_reviewed"),item:item,identity:id,frames:frames))
        let alternate = NativeAcousticTarget(source_id:item.id,polish:item.polish,segments:["a","ba"],
            review_status:"draft",review_receipt:nil,variants:target().variants+target("unknown").variants)
        XCTAssertNil(NativeW23DraftEvidence.evaluate(target:alternate,item:item,identity:id,frames:frames))
    }
}
