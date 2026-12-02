import Foundation

/// Deliberately separate from NativeBoundAcousticTarget: draft dictionaries
/// can support engineering measurements, never native-reviewed grading.
struct NativeW23DraftTargetDocument: Decodable {
    let schema: Int
    let adapter_sha256: String
    let dictionary_sha256: String
    let document: NativeAcousticTargetDocument

    static func decode(_ data: Data, identity: NativeW23AdapterIdentity) -> [String: NativeAcousticTarget]? {
        guard (1...4_000_000).contains(data.count),
              let decoded = try? JSONDecoder().decode(Self.self,from:data),
              decoded.schema == 1, decoded.adapter_sha256 == identity.adapterDigest,
              decoded.dictionary_sha256 == NativeW23AdapterIdentity.dictionaryDigest,
              decoded.document.schema_version == 1, decoded.document.status == "research_only",
              (1...482).contains(decoded.document.targets.count) else { return nil }
        var result: [String:NativeAcousticTarget] = [:]
        for target in decoded.document.targets {
            guard !target.source_id.isEmpty, target.source_id.count <= 180,
                  target.review_status == "draft", target.review_receipt == nil,
                  result[target.source_id] == nil else { return nil }
            result[target.source_id] = target
        }
        return result
    }
}

/// Continuous, uncalibrated measurements of all supported draft variants.
/// Nothing here returns a percentage, correction, or NativeSpeechFeedback.
struct NativeW23DraftEvidence: Equatable, Sendable {
    struct Phone: Equatable, Sendable {
        let token: String
        let segments: [Int]
        let meanLogProbability: Double
        let meanCompetitorMargin: Double
    }
    struct Variant: Equatable, Sendable {
        let sequenceLogProbabilityPerFrame: Double
        let phones: [Phone]
        let segmentMeanMargins: [Double?]
    }
    let sourceText: String
    let segments: [String]
    let variants: [Variant]

    static func evaluate(target: NativeAcousticTarget, item: LessonItem,
                         identity: NativeW23AdapterIdentity, frames: [[Double]]) -> Self? {
        func exact(_ a:String,_ b:String) -> Bool { a.utf8.elementsEqual(b.utf8) }
        guard target.review_status == "draft", target.review_receipt == nil,
              target.source_id == item.id, item.referenceReview != "practice_only",
              exact(target.polish,item.polish), let original = item.pronunciationSegments?.segments,
              (1...32).contains(original.count), original.count == target.segments.count,
              original.allSatisfy({ !$0.isEmpty }), exact(original.joined(),item.polish),
              zip(original,target.segments).allSatisfy({ exact($0.0,$0.1) }),
              (1...16).contains(target.variants.count),
              frames.first?.count == identity.classCount else { return nil }
        let lexical = Set(original.indices.filter { original[$0].contains { $0.isLetter || $0.isNumber } })
        guard !lexical.isEmpty else { return nil }
        var variants: [Variant] = []
        for candidate in target.variants {
            guard (1...80).contains(candidate.phones.count),
                  let ids = identity.ids(for:candidate.phones.map(\.token)) else { return nil }
            var last = -1
            var covered = Set<Int>()
            for phone in candidate.phones {
                guard let first = phone.segments.first, let end = phone.segments.last,
                      first >= 0, end < original.count, first <= end, first >= last,
                      phone.segments == Array(first...end),
                      Set(phone.segments).isSubset(of:lexical) else { return nil }
                last = first
                covered.formUnion(phone.segments)
            }
            guard covered == lexical,
                  let alignment = NativeCTCEvidence.evaluate(logProbabilities:frames,target:ids,blank:0),
                  alignment.phones.count == candidate.phones.count else { return nil }
            let phones = zip(candidate.phones,alignment.phones).map { source,evidence in
                Phone(token:source.token,segments:source.segments,
                      meanLogProbability:evidence.meanLogProbability,
                      meanCompetitorMargin:evidence.meanCompetitorMargin)
            }
            let margins = original.indices.map { index -> Double? in
                let owners = phones.filter { $0.segments.contains(index) }
                guard !owners.isEmpty else { return nil }
                return owners.map(\.meanCompetitorMargin).reduce(0,+)/Double(owners.count)
            }
            variants.append(.init(sequenceLogProbabilityPerFrame:alignment.sequenceLogProbabilityPerFrame,
                                  phones:phones,segmentMeanMargins:margins))
        }
        // Every accepted draft variant must be supported. Never select one
        // favorable variant and silently remove the others.
        return .init(sourceText:item.polish,segments:original,variants:variants)
    }
}
