import Foundation

/// A transcript-match estimate, NOT calibrated acoustic phoneme or syllable
/// grading. Only the actual output of local Polish speech recognition is
/// compared with the original source text. No response => no numeric score.
enum NativePronunciationTextAlignment {
    private static let polishLocale = Locale(identifier: "pl_PL")

    static func comparable(_ value: String) -> [Character] {
        let normalized = value.precomposedStringWithCanonicalMapping
            .lowercased(with: polishLocale)
        return normalized.filter { $0.isLetter || $0.isNumber }.map { $0 }
    }

    // Word boundaries are not themselves acoustic errors. But an identical
    // concatenation of letters does not establish that a different lexical
    // segmentation was correctly recognized (e.g. na pewno / napewno).
    // Whitespace and ordinary punctuation are normalized, not scored.
    private static func lexicalWords(_ value: String) -> [String] {
        let normalized = value.precomposedStringWithCanonicalMapping.lowercased(with: polishLocale)
        return normalized.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    // Normalize only standalone cardinal numbers from the existing 1–20
    // lesson. This addresses ASR orthography, not acoustic pronunciation.
    private static let cardinalWords = [
        "jeden", "dwa", "trzy", "cztery", "pięć", "sześć", "siedem", "osiem",
        "dziewięć", "dziesięć", "jedenaście", "dwanaście", "trzynaście",
        "czternaście", "piętnaście", "szesnaście", "siedemnaście",
        "osiemnaście", "dziewiętnaście", "dwadzieścia"
    ]

    private static func recognizedText(_ text: String, for reference: String) -> String {
        let target = reference.precomposedStringWithCanonicalMapping
            .lowercased(with: polishLocale).trimmingCharacters(in: .whitespacesAndNewlines)
        guard cardinalWords.contains(target) else { return text }
        var spoken = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Accept at most one terminal ASR punctuation mark. Never concatenate
        // separated digits or remove decimal points, currency or signs.
        if let last = spoken.last, ".!?".contains(last) { spoken.removeLast() }
        guard let n = Int(spoken), (1...cardinalWords.count).contains(n),
              spoken == String(n) else { return text }
        return cardinalWords[n-1]
    }

    static func assess(reference: String, recognized: String,
                       sourceSegments: [String]?) -> NativeSpeechFeedback {
        let segments: [String]
        if let sourceSegments, !sourceSegments.isEmpty,
           sourceSegments.allSatisfy({ !$0.isEmpty }),
           sourceSegments.joined().utf8.elementsEqual(reference.utf8), sourceSegments.count <= 32 {
            segments = sourceSegments
        } else {
            // Original words only when there are no authored boundaries:
            // never manufacture phoneme/syllable boundaries to show a score.
            segments = splitWordsPreservingWhitespace(reference)
        }
        let normalizedRecognition = recognizedText(recognized, for: reference)
        let expected = comparable(reference), heard = comparable(normalizedRecognition)
        guard !expected.isEmpty, !heard.isEmpty else {
            return .inconclusive("Speech was not recognized clearly. Try another recording.")
        }
        guard expected.count <= 400, heard.count <= 400 else {
            return .inconclusive("This recording could not be matched reliably. Try again.")
        }
        if expected == heard && lexicalWords(reference) != lexicalWords(normalizedRecognition) {
            return .inconclusive("Recognition did not confirm the word boundaries. Try another recording.")
        }
        var owners: [Int] = []
        for (index, segment) in segments.enumerated() {
            owners.append(contentsOf: Array(repeating: index, count: comparable(segment).count))
        }
        guard owners.count == expected.count else {
            return .inconclusive("The original Polish text could not be aligned.")
        }

        let rows = expected.count + 1, columns = heard.count + 1
        var distance = Array(repeating: Array(repeating: 0, count: columns), count: rows)
        for i in 0..<rows { distance[i][0] = i }
        for j in 0..<columns { distance[0][j] = j }
        for i in 1..<rows {
            for j in 1..<columns {
                let cost = expected[i-1] == heard[j-1] ? 0 : 1
                distance[i][j] = min(distance[i-1][j-1] + cost,
                                     distance[i-1][j] + 1,
                                     distance[i][j-1] + 1)
            }
        }

        // Keep the whole-utterance edit distance unchanged. For colours,
        // examine all equally optimal alignments, not just a chosen tie-break.
        let hints = stableHints(expected: expected, heard: heard, owners: owners,
                                segmentCount: segments.count, distance: distance)
        let difference = distance[expected.count][heard.count]
        let maximumLength = Double(Swift.max(expected.count, heard.count))
        let errorRatio = Double(difference) / maximumLength
        let similarity = Swift.max(0.0, 1.0 - errorRatio)
        let score = Int((similarity * 100.0).rounded())
        let parts = segments.enumerated().map {
            NativeColourPart(polish: $0.element, hint: hints[$0.offset])
        }
        return .onDeviceRecognition(score: score, parts: parts)
    }

    private struct Edge {
        let from: Int
        let to: Int
        let owner: Int
        let match: Bool
    }

    private struct Bounds {
        // close: correct / (correct + errors) >= 17/20
        // review: correct / (correct + errors) >= 1/2
        // Linear integer expressions avoid floating rounding at thresholds.
        var closeLow = Int.max
        var closeHigh = Int.min
        var reviewLow = Int.max
        var reviewHigh = Int.min

        static let zero = Bounds(closeLow: 0, closeHigh: 0, reviewLow: 0, reviewHigh: 0)

        mutating func include(_ previous: Bounds, close: Int, review: Int) {
            guard previous.closeLow != Int.max else { return }
            closeLow = min(closeLow, previous.closeLow + close)
            closeHigh = max(closeHigh, previous.closeHigh + close)
            reviewLow = min(reviewLow, previous.reviewLow + review)
            reviewHigh = max(reviewHigh, previous.reviewHigh + review)
        }

        var hint: NativeColourPart.Hint {
            if closeLow >= 0 { return .close }
            if closeHigh < 0 && reviewLow >= 0 { return .review }
            if reviewHigh < 0 { return .focus }
            return .uncertain
        }
    }

    private static func stableHints(expected: [Character], heard: [Character],
                                    owners: [Int], segmentCount: Int,
                                    distance: [[Int]]) -> [NativeColourPart.Hint] {
        let rows = expected.count + 1, columns = heard.count + 1
        let final = rows * columns - 1
        var reachable = Array(repeating: false, count: final+1)
        reachable[final] = true
        var edges = [Edge]()
        // Follow every optimal predecessor from the final cell. Reverse
        // traversal guarantees the resulting reversed edges are topological.
        for i in stride(from: rows-1, through: 0, by: -1) {
            for j in stride(from: columns-1, through: 0, by: -1) {
                let to = i*columns+j
                guard reachable[to], to > 0 else { continue }
                func append(_ pi: Int, _ pj: Int, owner: Int, match: Bool) {
                    let from = pi*columns+pj
                    reachable[from] = true
                    edges.append(Edge(from: from, to: to, owner: owner, match: match))
                }
                let d = distance[i][j]
                if i > 0 && j > 0 {
                    let match = expected[i-1] == heard[j-1]
                    if distance[i-1][j-1] + (match ? 0 : 1) == d {
                        append(i-1, j-1, owner: owners[i-1], match: match)
                    }
                }
                if i > 0 && distance[i-1][j]+1 == d {
                    append(i-1, j, owner: owners[i-1], match: false)
                }
                if j > 0 && distance[i][j-1]+1 == d {
                    append(i, j-1, owner: owners[min(max(i-1,0),owners.count-1)], match: false)
                }
            }
        }
        let lexical = Set(owners)
        var hints = Array(repeating: NativeColourPart.Hint.uncertain, count: segmentCount)
        // The common unique-alignment path is O(number of edits/matches).
        if edges.count == reachable.filter({ $0 }).count - 1 {
            var correct = Array(repeating: 0, count: segmentCount)
            var errors = correct
            for edge in edges {
                if edge.match { correct[edge.owner] += 1 }
                else { errors[edge.owner] += 1 }
            }
            for index in lexical {
                let c = correct[index], e = errors[index]
                hints[index] = 3*c >= 17*e ? .close : c >= e ? .review : .focus
            }
            return hints
        }
        // Keep pathological long, repetitive inputs bounded. Overall
        // transcript agreement remains valid; uncertain colours are honest.
        guard edges.count * lexical.count <= 2_000_000 else { return hints }
        for index in lexical {
            var bounds = Array(repeating: Bounds(), count: final+1)
            bounds[0] = .zero
            for edge in edges.reversed() {
                let owns = edge.owner == index
                let close = owns ? (edge.match ? 3 : -17) : 0
                let review = owns ? (edge.match ? 1 : -1) : 0
                let prior = bounds[edge.from]
                bounds[edge.to].include(prior, close: close, review: review)
            }
            hints[index] = bounds[final].hint
        }
        return hints
    }

    private static func splitWordsPreservingWhitespace(_ text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var previousWasSpace: Bool?
        for char in text {
            let isSpace = char.isWhitespace
            if let previousWasSpace, previousWasSpace != isSpace {
                parts.append(current)
                current = ""
            }
            current.append(char)
            previousWasSpace = isSpace
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }
}
