import Foundation

/// Deterministic CPU reference frontend for 16 kHz signed PCM16. Matches the
/// candidate Kaldi 80-bin, no-dither, snip-edges desktop research frontend.
/// Training preprocessing and physical-device latency still require validation.
enum NativeKaldiFbank {
    static let sampleRate = 16_000
    static let windowSize = 400
    static let hopSize = 160
    static let fftSize = 512
    static let bins = 80
    private static let floor = Double(Float.ulpOfOne)
    private static let window: [Double] = (0..<windowSize).map { i in
        pow(0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(windowSize - 1)), 0.85)
    }
    private static let reversal: [Int] = (0..<fftSize).map { n in
        var x = n, y = 0
        for _ in 0..<9 { y = (y << 1) | (x & 1); x >>= 1 }
        return y
    }
    private static let roots: [(Double, Double)] = (0..<(fftSize / 2)).map { k in
        let angle = -2 * Double.pi * Double(k) / Double(fftSize)
        return (cos(angle), sin(angle))
    }
    private static let filters: [[(Int, Double)]] = {
        func mel(_ hz: Double) -> Double { 1127 * log1p(hz / 700) }
        let low = mel(20), high = mel(Double(sampleRate) / 2)
        let delta = (high - low) / Double(bins + 1)
        return (0..<bins).map { b in
            let left = low + Double(b) * delta
            let center = left + delta, right = center + delta
            return (0..<(fftSize / 2)).compactMap { k in
                let m = mel(Double(k * sampleRate) / Double(fftSize))
                let weight = min((m - left) / (center - left), (right - m) / (right - center))
                return weight > 0 ? (k, weight) : nil
            }
        }
    }()

    /// No padding or arbitrary truncation. The raw PCM16 scale is deliberate:
    /// normalizing to [-1,1] changes the absolute log-energy distribution.
    static func features(pcm16 samples: [Int16]) -> [[Double]]? {
        guard samples.count >= windowSize, samples.count <= sampleRate * 10 else { return nil }
        let frames = 1 + (samples.count - windowSize) / hopSize
        var result = [[Double]]()
        result.reserveCapacity(frames)
        for frame in 0..<frames {
            let start = frame * hopSize
            var values = (start..<(start + windowSize)).map { Double(samples[$0]) }
            let dc = values.reduce(0, +) / Double(windowSize)
            for i in values.indices { values[i] -= dc }
            // Descending order preserves the original previous sample.
            for i in stride(from: windowSize - 1, through: 1, by: -1) {
                values[i] -= 0.97 * values[i - 1]
            }
            values[0] *= 0.03
            var real = Array(repeating: 0.0, count: fftSize)
            var imag = real
            for i in values.indices { real[reversal[i]] = values[i] * window[i] }
            var size = 2
            while size <= fftSize {
                let half = size / 2
                for base in stride(from: 0, to: fftSize, by: size) {
                    for j in 0..<half {
                        let a = base + j, b = a + half
                        let (wr, wi) = roots[j * fftSize / size]
                        let tr = wr * real[b] - wi * imag[b]
                        let ti = wr * imag[b] + wi * real[b]
                        real[b] = real[a] - tr; imag[b] = imag[a] - ti
                        real[a] += tr; imag[a] += ti
                    }
                }
                size *= 2
            }
            let powers = (0..<(fftSize / 2)).map { real[$0] * real[$0] + imag[$0] * imag[$0] }
            result.append(filters.map { filter in
                log(max(floor, filter.reduce(0.0) { $0 + powers[$1.0] * $1.1 }))
            })
        }
        return result
    }

    static func utteranceMeanNormalized(_ features: [[Double]]) -> [[Double]]? {
        guard !features.isEmpty, features.count <= 1000,
              features.allSatisfy({ $0.count == bins && $0.allSatisfy(\.isFinite) }) else { return nil }
        var mean = Array(repeating: 0.0, count: bins)
        for row in features { for b in 0..<bins { mean[b] += row[b] } }
        for b in 0..<bins { mean[b] /= Double(features.count) }
        return features.map { row in (0..<bins).map { row[$0] - mean[$0] } }
    }
}
