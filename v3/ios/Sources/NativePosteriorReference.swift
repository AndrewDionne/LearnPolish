import Foundation

/// Unlabelled acoustic reference representation. This is the native equivalent
/// of posterior_reference.py, not a pronunciation score or phoneme dictionary.
/// A prepared reference can be reused across multiple takes without rerunning
/// its encoder. Only compatible model/frontend coordinates can be compared.
struct NativePosteriorReference: Sendable {
    static let maxFrames = 250
    private static let minNonblankMass = 0.20
    private static let gapPenalty = 0.15

    let modelRevision: String
    let frontendID: String
    let blank: Int
    let classCount: Int
    private let vectors: [[Double]]

    var speechFrameCount: Int { vectors.count }

    init?(modelRevision: String, frontendID: String,
          logProbabilities: [[Double]], blank: Int = 0) {
        guard !modelRevision.isEmpty, !frontendID.isEmpty,
              (1...Self.maxFrames).contains(logProbabilities.count),
              let first = logProbabilities.first, (3...1024).contains(first.count),
              (0..<first.count).contains(blank) else { return nil }
        var result: [[Double]] = []
        for row in logProbabilities {
            guard row.count == first.count,
                  row.allSatisfy({ $0.isFinite && $0 <= 0.000001 }) else { return nil }
            let probabilities = row.map { exp($0) }
            guard abs(probabilities.reduce(0,+)-1) <= 0.001 else { return nil }
            let speech = probabilities.enumerated().reduce(0.0) {
                $0 + ($1.offset == blank ? 0 : $1.element)
            }
            if speech >= Self.minNonblankMass {
                result.append(probabilities.enumerated().compactMap {
                    $0.offset == blank ? nil : sqrt($0.element / speech)
                })
            }
        }
        self.modelRevision = modelRevision
        self.frontendID = frontendID
        self.blank = blank
        classCount = first.count
        vectors = result
    }

    /// Squared Hellinger distance with tempo-tolerant DTW and a fixed gap
    /// penalty. Exactly mirrors the already-tested Python research metric.
    /// No evidence (e.g. all blank) returns nil, never zero or perfect match.
    func distance(to other: Self) -> Double? {
        guard modelRevision == other.modelRevision, frontendID == other.frontendID,
              blank == other.blank, classCount == other.classCount,
              !vectors.isEmpty, !other.vectors.isEmpty else { return nil }
        let count = other.vectors.count
        var previous = Array(repeating: Double.infinity, count: count+1)
        var current = previous
        previous[0] = 0
        for a in vectors {
            current[0] = .infinity
            for j in 1...count {
                let b = other.vectors[j-1]
                var dot = 0.0
                for c in a.indices { dot += a[c] * b[c] }
                let cost = min(1.0, max(0.0, 1.0-dot))
                current[j] = cost + min(previous[j-1],
                                        previous[j]+Self.gapPenalty,
                                        current[j-1]+Self.gapPenalty)
            }
            swap(&previous, &current)
        }
        let distance = previous[count]/Double(max(vectors.count,count))
        return distance.isFinite ? distance : nil
    }
}
