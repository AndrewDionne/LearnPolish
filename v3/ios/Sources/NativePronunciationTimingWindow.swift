import Foundation

/// Device-local diagnostic values only. No audio, source ID, recognized text,
/// learner identity, score, wall-clock timestamp or persisted history.
struct NativePronunciationTimingWindow {
    enum Rejection: CaseIterable, Hashable {
        case duration, silence, clipping, format, unavailable
    }
    enum Outcome: Equatable {
        case scored, inconclusive, failed, captureFailed
        case qualityRejected(Rejection)
    }
    struct Sample: Equatable {
        let warmAtStop: Bool
        let milliseconds: Int
        let outcome: Outcome
    }
    struct Summary: Equatable {
        let attempts: Int
        let scored: Int
        let inconclusive: Int
        let failed: Int
        let captureFailed: Int
        let qualityRejected: Int
        let rejectionCounts: [Rejection: Int]
        let scoredP50: Int?
        let scoredP95: Int?
    }
    static let capacity = 40
    private(set) var samples: [Sample] = []

    mutating func record(warmAtStop: Bool, elapsed: TimeInterval, outcome: Outcome) {
        guard elapsed.isFinite, (0...3600).contains(elapsed) else { return }
        samples.append(.init(warmAtStop: warmAtStop,
                             milliseconds: Int((elapsed*1000).rounded()), outcome: outcome))
        if samples.count > Self.capacity {
            samples.removeFirst(samples.count-Self.capacity)
        }
    }

    func summary(warm: Bool) -> Summary {
        let selected = samples.filter { $0.warmAtStop == warm }
        let scored = selected.filter { $0.outcome == .scored }.map(\.milliseconds).sorted()
        func nearestRank(_ fraction: Double) -> Int? {
            guard !scored.isEmpty else { return nil }
            let index = max(0, Int(ceil(fraction * Double(scored.count))) - 1)
            return scored[index]
        }
        var rejections: [Rejection: Int] = [:]
        for sample in selected {
            if case .qualityRejected(let reason) = sample.outcome {
                rejections[reason, default: 0] += 1
            }
        }
        return .init(attempts: selected.count, scored: scored.count,
                     inconclusive: selected.filter { $0.outcome == .inconclusive }.count,
                     failed: selected.filter { $0.outcome == .failed }.count,
                     captureFailed: selected.filter { $0.outcome == .captureFailed }.count,
                     qualityRejected: rejections.values.reduce(0, +), rejectionCounts: rejections,
                     scoredP50: nearestRank(0.5), scoredP95: nearestRank(0.95))
    }
}
