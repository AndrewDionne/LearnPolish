import Foundation

/// Reviewed source mapping is separate from model vocabulary and calibration.
/// No English pronunciation guide, guessed spelling-to-phone conversion, or
/// raw output class number can be substituted for a reviewed target.
struct NativeAcousticTargetDocument: Decodable {
    let schema_version: Int
    let status: String
    let targets: [NativeAcousticTarget]
}

struct NativeAcousticTarget: Decodable {
    struct Phone: Decodable, Equatable {
        let token: String
        let segments: [Int]
    }
    struct Variant: Decodable, Equatable {
        let phones: [Phone]
        let stressed_segments: [Int]?
    }
    let source_id: String
    let polish: String
    let segments: [String]
    let review_status: String
    let review_receipt: String?
    let variants: [Variant]
}

/// Must be constructed from the exact original model/tokenizer pair. An
/// inventory count alone is not proof of identity. No such Polish pair is
/// currently approved or bundled in the app.
struct NativeAcousticVocabulary {
    let modelRevision: String
    let tokenizerDigest: String
    let tokens: [String: Int]
    let blank: Int
    let excluded: Set<Int>

    init?(modelRevision: String, tokenizerDigest: String, tokens: [String: Int],
          blank: Int, excluded: Set<Int>) {
        let width = tokens.count
        guard !modelRevision.isEmpty,
              tokenizerDigest.utf8.count == 64,
              tokenizerDigest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              (3...1024).contains(width),
              Set(tokens.values) == Set(0..<width),
              (0..<width).contains(blank),
              excluded.allSatisfy({ (0..<width).contains($0) }),
              tokens.keys.allSatisfy({ !$0.isEmpty && !$0.contains(where: \.isWhitespace) })
        else { return nil }
        self.modelRevision = modelRevision
        self.tokenizerDigest = tokenizerDigest
        self.tokens = tokens
        self.blank = blank
        self.excluded = excluded.union([blank])
    }
}

struct NativeBoundAcousticTarget {
    struct Phone: Equatable {
        let token: String
        let id: Int
        let segments: [Int]
    }
    struct Variant: Equatable {
        let phones: [Phone]
        let stressedSegments: [Int]
    }
    let sourceID: String
    let sourceText: String
    let segments: [String]
    let reviewReceipt: String
    let modelRevision: String
    let tokenizerDigest: String
    let classCount: Int
    let blank: Int
    let excluded: Set<Int>
    let variants: [Variant]

    /// Fail closed for stale source, draft/unmapped variants or tokenization
    /// incompatibility. Never drop a valid linguistic variant to improve a
    /// model's apparent correctness.
    static func bind(_ target: NativeAcousticTarget, to item: LessonItem,
                     vocabulary: NativeAcousticVocabulary) -> Self? {
        func exact(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }
        guard target.source_id == item.id,
              item.referenceReview != "practice_only",
              exact(target.polish, item.polish),
              (1...32).contains(target.segments.count),
              target.segments.allSatisfy({ !$0.isEmpty }),
              exact(target.segments.joined(), item.polish),
              let original = item.pronunciationSegments?.segments,
              original.count == target.segments.count,
              zip(original, target.segments).allSatisfy({ exact($0.0, $0.1) }),
              target.review_status == "native_reviewed",
              let receipt = target.review_receipt,
              !receipt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              receipt.count <= 200, (1...16).contains(target.variants.count)
        else { return nil }
        let lexical = Set(original.indices.filter { index in
            original[index].contains { $0.isLetter || $0.isNumber }
        })
        guard !lexical.isEmpty else { return nil }
        var variants: [Variant] = []
        for variant in target.variants {
            guard (1...80).contains(variant.phones.count) else { return nil }
            var previous = -1
            var covered = Set<Int>()
            var phones: [Phone] = []
            for phone in variant.phones {
                guard phone.token.utf8.elementsEqual(phone.token.precomposedStringWithCanonicalMapping.utf8),
                      let id = vocabulary.tokens[phone.token], !vocabulary.excluded.contains(id),
                      let first = phone.segments.first, let last = phone.segments.last,
                      first >= 0, last < original.count, first <= last, first >= previous,
                      phone.segments == Array(first...last),
                      Set(phone.segments).isSubset(of: lexical) else { return nil }
                previous = first
                covered.formUnion(phone.segments)
                phones.append(.init(token: phone.token, id: id, segments: phone.segments))
            }
            let stressed = variant.stressed_segments ?? []
            guard covered == lexical, Set(stressed).count == stressed.count,
                  Set(stressed).isSubset(of: lexical) else { return nil }
            let bound = Variant(phones: phones, stressedSegments: stressed)
            guard !variants.contains(bound) else { return nil }
            variants.append(bound)
        }
        return Self(sourceID: item.id, sourceText: item.polish, segments: original,
                    reviewReceipt: receipt, modelRevision: vocabulary.modelRevision,
                    tokenizerDigest: vocabulary.tokenizerDigest, classCount: vocabulary.tokens.count,
                    blank: vocabulary.blank, excluded: vocabulary.excluded, variants: variants)
    }
}

/// Evidence for each accepted variant, with explicit original source segment
/// ownership. A shared phone retains the same occurrence identity across
/// adjacent segments. Do not sum repeated segment entries as extra phones.
struct NativeSourceAcousticEvidence {
    struct VariantEvidence {
        let variantIndex: Int
        let sequence: NativeCTCSequenceEvidence
        let phoneIndicesBySegment: [[Int]]
    }
    let sourceID: String
    let modelRevision: String
    let tokenizerDigest: String
    let variants: [VariantEvidence]

    /// No best-variant correction or score is emitted: calibration must
    /// consider all acceptable variants and independently validated ambiguity.
    static func evaluate(target: NativeBoundAcousticTarget, frames: [[Double]],
                         modelRevision: String, tokenizerDigest: String) -> Self? {
        guard target.modelRevision == modelRevision,
              target.tokenizerDigest == tokenizerDigest,
              frames.first?.count == target.classCount else { return nil }
        var results: [VariantEvidence] = []
        for (index, variant) in target.variants.enumerated() {
            guard let sequence = NativeCTCEvidence.evaluate(logProbabilities: frames,
                target: variant.phones.map(\.id), blank: target.blank,
                excludedCompetitors: target.excluded) else { continue }
            let ownership = target.segments.indices.map { segment in
                variant.phones.indices.filter { variant.phones[$0].segments.contains(segment) }
            }
            results.append(.init(variantIndex: index, sequence: sequence,
                                 phoneIndicesBySegment: ownership))
        }
        guard !results.isEmpty else { return nil }
        return Self(sourceID: target.sourceID, modelRevision: modelRevision,
                    tokenizerDigest: tokenizerDigest, variants: results)
    }
}
