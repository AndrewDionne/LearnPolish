import Foundation

/// Device-local diagnostic values only. No audio, source ID, recognized text,
/// learner identity, score, wall-clock timestamp or persisted history.
struct NativePronunciationTimingWindow {
    enum Outcome: Equatable { case scored, inconclusive, failed }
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
        return .init(attempts: selected.count, scored: scored.count,
                     inconclusive: selected.filter { $0.outcome == .inconclusive }.count,
                     failed: selected.filter { $0.outcome == .failed }.count,
                     scoredP50: nearestRank(0.5), scoredP95: nearestRank(0.95))
    }
}
