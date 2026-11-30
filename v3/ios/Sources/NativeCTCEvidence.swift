import Foundation

/// Research-only acoustic evidence. No learner score is derived from an
/// uncalibrated model probability or a forced alignment.
struct NativeCTCPhoneEvidence: Equatable {
    let token: Int
    let firstFrame: Int
    let endFrame: Int // exclusive
    let meanLogProbability: Double
    let meanCompetitorMargin: Double
}

struct NativeCTCSequenceEvidence: Equatable {
    let sequenceLogProbability: Double
    let frameCount: Int
    let phones: [NativeCTCPhoneEvidence]

    var sequenceLogProbabilityPerFrame: Double {
        sequenceLogProbability / Double(frameCount)
    }
}

/// Model-independent, local-only CTC forward + Viterbi implementation.
/// The caller supplies real normalized model outputs and exact vocabulary IDs.
/// No audio, networking, model downloads, transcript or UI dependencies.
enum NativeCTCEvidence {
    static func evaluate(
        logProbabilities frames: [[Double]],
        target: [Int],
        blank: Int,
        excludedCompetitors: Set<Int> = []
    ) -> NativeCTCSequenceEvidence? {
        let count = frames.count
        guard (1...2000).contains(count), (1...80).contains(target.count),
              let first = frames.first, (3...1024).contains(first.count) else { return nil }
        let vocab = first.count
        let excluded = excludedCompetitors.union([blank])
        guard (0..<vocab).contains(blank),
              excluded.allSatisfy({ (0..<vocab).contains($0) }),
              target.allSatisfy({ (0..<vocab).contains($0) && !excluded.contains($0) }),
              Set(target).allSatisfy({ token in
                  (0..<vocab).contains { !excluded.contains($0) && $0 != token }
              }) else { return nil }
        for row in frames {
            guard row.count == vocab,
                  row.allSatisfy({ $0.isFinite && $0 <= 0.000001 }),
                  abs(row.reduce(0.0, { $0 + exp($1) }) - 1.0) <= 0.001 else { return nil }
        }
        var states = [blank]
        for token in target { states.append(contentsOf: [token, blank]) }
        let width = states.count
        let neg = -Double.infinity
        var forward = Array(repeating: neg, count: width)
        var best = forward
        forward[0] = first[blank]
        forward[1] = first[target[0]]
        best = forward
        // Bounded by 2,000 * 161 states. Int16 fits every predecessor.
        var back = Array(repeating: Int16(-1), count: count * width)

        for frame in 1..<count {
            var nextForward = Array(repeating: neg, count: width)
            var nextBest = nextForward
            for s in 0..<width {
                let token = states[s]
                var total = forward[s]
                var predecessor = s
                if s >= 1 {
                    total = logAdd(total, forward[s - 1])
                    if best[s - 1] > best[predecessor] { predecessor = s - 1 }
                }
                if s >= 2 && token != blank && token != states[s - 2] {
                    total = logAdd(total, forward[s - 2])
                    if best[s - 2] > best[predecessor] { predecessor = s - 2 }
                }
                let p = frames[frame][token]
                nextForward[s] = total + p
                if best[predecessor].isFinite {
                    nextBest[s] = best[predecessor] + p
                    back[frame * width + s] = Int16(predecessor)
                }
            }
            forward = nextForward
            best = nextBest
        }

        let sequence = logAdd(forward[width - 1], forward[width - 2])
        var state = best[width - 1] >= best[width - 2] ? width - 1 : width - 2
        guard sequence.isFinite, best[state].isFinite else { return nil }
        var assigned = Array(repeating: [Int](), count: target.count)
        for frame in stride(from: count - 1, through: 0, by: -1) {
            if state % 2 == 1 { assigned[state / 2].append(frame) }
            if frame > 0 {
                state = Int(back[frame * width + state])
                guard state >= 0 else { return nil }
            }
        }
        var phones: [NativeCTCPhoneEvidence] = []
        for (token, indices) in zip(target, assigned) {
            guard let firstFrame = indices.last, let lastFrame = indices.first else { return nil }
            var probability = 0.0
            var margin = 0.0
            for frame in indices {
                let row = frames[frame]
                var competitor = neg
                for id in 0..<vocab where id != token && !excluded.contains(id) {
                    competitor = max(competitor, row[id])
                }
                guard competitor.isFinite else { return nil }
                probability += row[token]
                margin += row[token] - competitor
            }
            let n = Double(indices.count)
            phones.append(NativeCTCPhoneEvidence(
                token: token, firstFrame: firstFrame, endFrame: lastFrame + 1,
                meanLogProbability: probability / n, meanCompetitorMargin: margin / n))
        }
        return NativeCTCSequenceEvidence(sequenceLogProbability: sequence,
                                         frameCount: count, phones: phones)
    }

    private static func logAdd(_ a: Double, _ b: Double) -> Double {
        let upper = max(a, b), lower = min(a, b)
        if upper == -Double.infinity { return upper }
        return upper + log1p(exp(lower - upper))
    }
}
