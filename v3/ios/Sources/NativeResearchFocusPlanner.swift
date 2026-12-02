import Foundation

/// Research-only recommendation experiment. No persisted learner mastery,
/// XP, grade, UI activation, or inference from transcript recognition.
/// Repeated evidence on distinct introduced words is required before
/// recommending a sound; newer inconclusive evidence supersedes older focus.
enum NativeResearchFocusPlanner {
    struct Attempt {
        let id: UUID
        let order: Int
        let projection: NativeResearchAcousticProjection
    }

    struct Recommendation: Equatable {
        let token: String
        let supportingSourceIDs: [String]
        let practiceSourceIDs: [String]
    }

    static func recommend(attempts: [Attempt],
                          targets: [NativeBoundAcousticTarget],
                          introducedRecordedSourceIDs: Set<String>,
                          modelRevision: String,
                          tokenizerDigest: String,
                          frontendID: String,
                          targetDigest: String,
                          limit: Int = 3) -> [Recommendation] {
        guard (1...6).contains(limit), attempts.count <= 5000,
              targets.count <= 5000,
              Set(attempts.map(\.id)).count == attempts.count,
              Set(attempts.map(\.order)).count == attempts.count,
              attempts.allSatisfy({ $0.order >= 0 }),
              Set(targets.map(\.sourceID)).count == targets.count
        else { return [] }
        let eligible = targets.filter {
            introducedRecordedSourceIDs.contains($0.sourceID) &&
            $0.modelRevision == modelRevision &&
            $0.tokenizerDigest == tokenizerDigest
        }
        let byID = Dictionary(uniqueKeysWithValues: eligible.map { ($0.sourceID, $0) })
        var latest: [String: Attempt] = [:]
        for attempt in attempts {
            let p = attempt.projection
            guard let t = byID[p.sourceID],
                  p.modelRevision == modelRevision,
                  p.tokenizerDigest == tokenizerDigest,
                  p.frontendID == frontendID, p.targetDigest == targetDigest,
                  p.acceptedVariantCount == t.variants.count,
                  p.segments.map(\.text) == t.segments
            else { continue }
            if (latest[p.sourceID]?.order ?? -1) < attempt.order {
                latest[p.sourceID] = attempt
            }
        }
        var support: [String: Set<String>] = [:]
        for (sourceID, attempt) in latest {
            let p = attempt.projection
            guard p.alignedVariantCount == p.acceptedVariantCount,
                  let t = byID[sourceID] else { continue }
            var tokens = Set<String>()
            for (index, segment) in p.segments.enumerated() where segment.hint == .focus {
                for token in segment.focusedTokens {
                    guard t.variants.allSatisfy({ variant in
                        variant.phones.contains { $0.token == token && $0.segments.contains(index) }
                    }) else { continue }
                    tokens.insert(token)
                }
            }
            for token in tokens { support[token, default: []].insert(sourceID) }
        }
        // Repeated curriculum IDs with the same lexical text are one word.
        func word(_ id: String) -> String {
            (byID[id]?.sourceText ?? "").precomposedStringWithCanonicalMapping
                .lowercased(with: Locale(identifier: "pl_PL"))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func distinctWords(_ ids: Set<String>) -> Int { Set(ids.map(word)).count }
        let ranked = support.filter { distinctWords($0.value) >= 2 }.sorted {
            let l = distinctWords($0.value), r = distinctWords($1.value)
            return l != r ? l > r : $0.key < $1.key
        }
        return ranked.prefix(limit).map { entry in
            let token = entry.key
            let supporting = entry.value.sorted()
            let candidates = eligible.filter { target in
                target.variants.allSatisfy { variant in
                    variant.phones.contains { $0.token == token }
                }
            }.map(\.sourceID).sorted()
            // First revisit evidenced words, then transfer to other introduced
            // examples with the same reviewed sound. At most six original IDs.
            var seenWords = Set<String>()
            let ordered = (supporting + candidates.filter { !entry.value.contains($0) })
                .filter { seenWords.insert(word($0)).inserted }
            return Recommendation(token: token, supportingSourceIDs: supporting,
                                  practiceSourceIDs: Array(ordered.prefix(6)))
        }
    }
}
