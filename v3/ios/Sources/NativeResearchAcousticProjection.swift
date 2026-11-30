import Foundation

/// Research-only interpretation of independently held-out calibration fits.
/// This is not a production release policy and cannot create NativeSpeechFeedback.
/// Case-control probabilities are not treated as representative learner probabilities.
struct NativeAcousticCalibrationProfile: Decodable {
    struct Bin: Decodable {
        let low: Double
        let high: Double
        let n: Int
        let correct: Int
        let probability: Double
    }
    struct Support: Decodable {
        let speakers: Int
        let words: Int
        let correct: Int
        let error: Int
    }
    struct Metrics: Decodable {
        let coverage: Double?
        let false_focus_rate_all_correct: Double?
        let error_focus_rate_all_errors: Double?
        let brier_on_covered: Double?
    }

    let status: String
    let production_enabled: Bool
    let model_revision: String
    let tokenizer_sha256: String
    let frontend_id: String
    let target_sha256: String
    let phone_group: String
    let sampling_protocol: String
    let development_support: Support
    let held_out_support: Support
    let bins: [Bin]
    let held_out: Metrics?

    /// Exact identity and bounded support checks, not authentication of a
    /// research receipt. Proposed feedback policy is deliberately research-only.
    func valid(model: String, tokenizer: String, frontend: String, targetDigest: String) -> Bool {
        guard status == "ISOTONIC_RESEARCH_ONLY", !production_enabled,
              sampling_protocol == "representative_learner_cohort",
              model_revision == model, tokenizer_sha256 == tokenizer,
              frontend_id == frontend, target_sha256 == targetDigest,
              !phone_group.isEmpty, (1...512).contains(bins.count),
              let held = held_out,
              let coverage = held.coverage, let falseFocus = held.false_focus_rate_all_correct,
              let detection = held.error_focus_rate_all_errors, let brier = held.brier_on_covered,
              [coverage,falseFocus,detection,brier].allSatisfy({ $0.isFinite && (0...1).contains($0) }),
              // Exploratory acceptance criteria, not validated release limits.
              coverage >= 0.60, falseFocus <= 0.10, detection >= 0.50
        else { return false }
        for support in [development_support, held_out_support] {
            guard support.speakers >= 10, support.words >= 10,
                  support.correct >= 20, support.error >= 20 else { return false }
        }
        var previous: Bin?
        var total = 0
        for bin in bins {
            guard bin.low.isFinite, bin.high.isFinite, bin.low <= bin.high,
                  abs(bin.low) <= 1000, abs(bin.high) <= 1000,
                  (12...100_000).contains(bin.n), (0...bin.n).contains(bin.correct),
                  bin.probability.isFinite,
                  abs(bin.probability - Double(bin.correct)/Double(bin.n)) <= 1e-9,
                  previous.map({ $0.high < bin.low && $0.probability <= bin.probability }) ?? true
            else { return false }
            total += bin.n
            guard total <= 100_000 else { return false }
            previous = bin
        }
        return true
    }

    func probability(for margin: Double) -> Double? {
        guard margin.isFinite, let first = bins.first, let last = bins.last,
              margin >= first.low, margin <= last.high else { return nil }
        for i in bins.indices {
            let bin = bins[i]
            let edge = i + 1 < bins.count ? (bin.high + bins[i+1].low)/2 : bin.high
            if margin <= edge { return bin.probability }
        }
        return nil
    }
}

/// Internal evidence projection; deliberately incompatible with the live
/// NativeSpeechFeedback enum. The probability range across accepted variants
/// is retained rather than selecting the variant that maximizes a grade.
struct NativeResearchAcousticProjection {
    enum Hint: Equatable { case close, review, focus, uncertain }
    struct Segment: Equatable {
        let text: String
        let hint: Hint
        let focusedTokens: [String]
    }
    let sourceID: String
    let modelRevision: String
    let tokenizerDigest: String
    let frontendID: String
    let targetDigest: String
    let segments: [Segment]
    let probabilityRange: ClosedRange<Double>?
    let alignedVariantCount: Int
    let acceptedVariantCount: Int

    static func make(target: NativeBoundAcousticTarget,
                     evidence: NativeSourceAcousticEvidence,
                     frontendID: String, targetDigest: String,
                     profiles: [NativeAcousticCalibrationProfile],
                     groupForToken: [String: String]) -> Self? {
        guard evidence.sourceID == target.sourceID,
              evidence.modelRevision == target.modelRevision,
              evidence.tokenizerDigest == target.tokenizerDigest,
              !frontendID.isEmpty, targetDigest.utf8.count == 64,
              targetDigest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { return nil }
        var byGroup: [String: NativeAcousticCalibrationProfile] = [:]
        var invalidGroups = Set<String>()
        for profile in profiles {
            let group = profile.phone_group
            if byGroup[group] != nil || invalidGroups.contains(group) {
                invalidGroups.insert(group)
                byGroup[group] = nil
            } else if profile.valid(model: target.modelRevision,
                                    tokenizer: target.tokenizerDigest,
                                    frontend: frontendID, targetDigest: targetDigest) {
                byGroup[group] = profile
            } else {
                invalidGroups.insert(group)
            }
        }

        let uncertain = target.segments.map { Segment(text: $0, hint: .uncertain, focusedTokens: []) }
        // Missing alignments cannot be eliminated to create a more favorable
        // score. A different accepted pronunciation may explain the evidence.
        guard evidence.variants.count == target.variants.count,
              Set(evidence.variants.map(\.variantIndex)) == Set(target.variants.indices)
        else {
            return Self(sourceID: target.sourceID, modelRevision: target.modelRevision,
                        tokenizerDigest: target.tokenizerDigest, frontendID: frontendID,
                        targetDigest: targetDigest, segments: uncertain, probabilityRange: nil,
                        alignedVariantCount: evidence.variants.count,
                        acceptedVariantCount: target.variants.count)
        }

        var probabilities = [[Double?]]()
        for (index, variant) in target.variants.enumerated() {
            guard let aligned = evidence.variants.first(where: { $0.variantIndex == index }),
                  aligned.sequence.phones.count == variant.phones.count,
                  aligned.sequence.phones.map(\.token) == variant.phones.map(\.id),
                  aligned.phoneIndicesBySegment == target.segments.indices.map({ segment in
                      variant.phones.indices.filter { variant.phones[$0].segments.contains(segment) }
                  }) else { return nil }
            probabilities.append(zip(variant.phones, aligned.sequence.phones).map { pair in
                guard let group = groupForToken[pair.0.token], let profile = byGroup[group]
                else { return nil }
                return profile.probability(for: pair.1.meanCompetitorMargin)
            })
        }
        let segments = target.segments.indices.map { segment -> Segment in
            var allClose = true
            var focusedConsensus: Set<String>?
            for (index, variant) in target.variants.enumerated() {
                let owners = variant.phones.indices.filter { variant.phones[$0].segments.contains(segment) }
                guard !owners.isEmpty, owners.allSatisfy({ probabilities[index][$0] != nil })
                else { return uncertain[segment] }
                if !owners.allSatisfy({ (probabilities[index][$0] ?? 0) >= 0.85 }) { allClose = false }
                let focused = Set(owners.compactMap { phone -> String? in
                    guard let p = probabilities[index][phone], p <= 0.35 else { return nil }
                    return variant.phones[phone].token
                })
                focusedConsensus = focusedConsensus.map { $0.intersection(focused) } ?? focused
            }
            let focused = (focusedConsensus ?? []).sorted()
            let hint: Hint = allClose ? .close : !focused.isEmpty ? .focus : .review
            return Segment(text: target.segments[segment], hint: hint, focusedTokens: focused)
        }
        var means: [Double] = []
        for variant in probabilities {
            let known = variant.compactMap { $0 }
            // Count each phoneme occurrence once, irrespective of how many
            // orthographic segments own it; never use a duration-weighted score.
            guard known.count == variant.count, !known.isEmpty else { means = []; break }
            means.append(known.reduce(0,+)/Double(known.count))
        }
        let range: ClosedRange<Double>?
        if means.count == target.variants.count, let low = means.min(), let high = means.max() {
            range = low...high
        } else {
            range = nil
        }
        return Self(sourceID: target.sourceID, modelRevision: target.modelRevision,
                    tokenizerDigest: target.tokenizerDigest, frontendID: frontendID,
                    targetDigest: targetDigest, segments: segments, probabilityRange: range,
                    alignedVariantCount: evidence.variants.count,
                    acceptedVariantCount: target.variants.count)
    }
}
