import Foundation

/// A separate test surface after learning, never a new prerequisite or
/// replacement for the source-led first-contact sequence.
enum NativeFocusedAssessmentKind: String, CaseIterable, Identifiable {
    case vocabulary, reading, listening, pronunciation, writtenRecall, spokenRecall

    var id: String { rawValue }
    var title: String {
        switch self {
        case .writtenRecall: return "Written recall"
        case .spokenRecall: return "Spoken recall"
        default: return rawValue.capitalized
        }
    }
    var isRecordedSpeech: Bool { self == .pronunciation || self == .spokenRecall }
    var symbol: String {
        switch self {
        case .vocabulary: return "rectangle.stack"
        case .reading: return "text.book.closed"
        case .listening: return "headphones"
        case .pronunciation, .spokenRecall: return "mic"
        case .writtenRecall: return "keyboard"
        }
    }
    var instruction: String {
        switch self {
        case .vocabulary: return "Choose the Polish word"
        case .reading: return "Choose the English meaning"
        case .listening: return "Listen and choose the meaning"
        case .pronunciation: return "Say the Polish without a reference or guide"
        case .writtenRecall: return "Write the Polish form you learned"
        case .spokenRecall: return "Say the Polish form you learned"
        }
    }
    var mode: PracticeMode {
        switch self {
        case .vocabulary, .reading, .writtenRecall: return .learn
        case .listening: return .listen
        case .pronunciation, .spokenRecall: return .speak
        }
    }
    var evidence: NativePracticeEvent.Evidence? {
        switch self {
        case .vocabulary: return .vocabularyRecall
        case .reading: return .readingRecall
        case .listening: return .listeningRecall
        case .pronunciation: return .pronunciationRecall
        case .writtenRecall: return .writtenRecall
        case .spokenRecall: return .spokenRecall
        }
    }
}

struct NativeFocusedAssessmentCard: Identifiable {
    let item: LessonItem
    let kind: NativeFocusedAssessmentKind
    let options: [String]
    // Adaptive insertion only: a study card tied to one genuine missed answer.
    var remedialMissID: UUID? = nil

    var id: String { item.id }
    var correctOption: String? {
        switch kind {
        case .vocabulary, .writtenRecall: return item.polish
        case .reading, .listening: return item.english
        case .pronunciation, .spokenRecall: return nil
        }
    }
    func acceptsAnswer(_ answer: String) -> Bool {
        guard remedialMissID == nil else { return false }
        return kind == .writtenRecall ? NativeWrittenRecall.usable(answer) : options.contains(answer)
    }

    func answerIsCorrect(_ answer: String) -> Bool {
        guard let correctOption, acceptsAnswer(answer) else { return false }
        return kind == .writtenRecall
            ? NativeWrittenRecall.matches(answer, taught: correctOption)
            : answer == correctOption
    }

    var prompt: String? {
        switch kind {
        case .vocabulary, .writtenRecall, .spokenRecall: return item.english
        case .reading, .pronunciation: return item.polish
        case .listening: return nil
        }
    }
}

/// Skill-specific results are projected exclusively from explicit focused-test
/// evidence. Older matching, dialogue and self-rated attempts cannot become
/// focused test results. Pronunciation recognition is not an acoustic grade.
struct NativeFocusedAssessmentSummary: Equatable {
    var answered = 0
    var correct = 0
    var lastAttempt: Date?
    var latestCorrect: Bool?
    private var latestEvent: NativePracticeEvent?

    static func results(kind: NativeFocusedAssessmentKind,
                        events: [NativePracticeEvent]) -> Self? {
        let items = byItem(kind: kind, events: events)
        guard !items.isEmpty else { return nil }
        var result = Self()
        for item in items.values {
            result.answered += item.answered
            result.correct += item.correct
            if let at = item.lastAttempt {
                result.lastAttempt = max(result.lastAttempt ?? at, at)
                if let event = item.latestEvent,
                   result.latestEvent.map({ NativePracticeJournal.eventOrder($0, event) }) ?? true {
                    result.latestEvent = event
                    result.latestCorrect = event.outcome == .recorded ? nil : event.outcome == .understood
                }
            }
        }
        return result
    }

    static func byItem(kind: NativeFocusedAssessmentKind,
                       events: [NativePracticeEvent]) -> [String: Self] {
        guard let evidence = kind.evidence else { return [:] }
        var result: [String: Self] = [:]
        for event in events where event.evidence == evidence && event.mode == kind.mode {
            guard kind.isRecordedSpeech ? event.outcome == .recorded :
                (event.outcome == .understood || event.outcome == .needsPractice) else { continue }
            var item = result[event.itemID] ?? Self()
            item.answered += 1
            if event.outcome == .understood { item.correct += 1 }
            item.lastAttempt = max(item.lastAttempt ?? event.at, event.at)
            if item.latestEvent.map({ NativePracticeJournal.eventOrder($0, event) }) ?? true {
                item.latestEvent = event
                item.latestCorrect = event.outcome == .recorded ? nil : event.outcome == .understood
            }
            result[event.itemID] = item
        }
        return result
    }
}

/// Frozen, bounded queue. All questions and all distractors come exclusively
/// from original vocabulary items with a saved introduction attempt.
enum NativeFocusedAssessmentQueue {
    static let batchLimit = 8

    private static func normalized(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping
            .lowercased(with: Locale(identifier: "pl_PL"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func snapshot(kind: NativeFocusedAssessmentKind,
                         lessons: [Lesson], records: [String: PracticeRecord],
                         limit: Int = batchLimit,
                         events: [NativePracticeEvent] = [],
                         allowedIDs: Set<String>? = nil,
                         targetIDs: Set<String>? = nil,
                         explicitIntroductions: Set<String> = [],
                         candidateLimit: Int = batchLimit) -> [NativeFocusedAssessmentCard] {
        guard limit > 0 else { return [] }
        var sourceIDs = Set<String>()
        let known = lessons.filter { $0.kind == "vocabulary" && $0.availableModes.contains(kind.mode) }.flatMap(\.items).filter {
            (allowedIDs?.contains($0.id) ?? true) &&
            NativeOpenBookIntroductions.contains($0.id, records: records, explicitIDs: explicitIntroductions) &&
            !$0.polish.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !$0.english.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            $0.referenceReview != "practice_only" &&
            sourceIDs.insert($0.id).inserted
        }
        // A choice question must not mark a second legitimate translation
        // wrong. Exclude ambiguous mappings rather than invent synonyms.
        var meanings = [String: Set<String>]()
        var spellings = [String: Set<String>]()
        for item in known {
            let p = normalized(item.polish), e = normalized(item.english)
            meanings[p, default: []].insert(e)
            spellings[e, default: []].insert(p)
        }
        // For unaided writing, reject ambiguous prompts across the full
        // original inventory, not merely the currently studied subset.
        let writtenForms = NativeWrittenRecall.formsByMeaning(lessons: lessons)
        var pairs = Set<String>()
        let eligible = known.filter { item in
            let p = normalized(item.polish), e = normalized(item.english)
            if kind == .pronunciation {
                return item.audio != nil && pairs.insert(p).inserted
            }
            if kind == .writtenRecall || kind == .spokenRecall {
                guard NativeWrittenRecall.eligible(item, forms: writtenForms),
                      kind != .spokenRecall || item.audio != nil else { return false }
                return pairs.insert(p).inserted
            }
            guard meanings[p]?.count == 1, spellings[e]?.count == 1 else { return false }
            return pairs.insert(p).inserted
        }
        let history = NativeFocusedAssessmentSummary.byItem(kind: kind, events: events)
        let candidates = eligible.enumerated().filter {
            (targetIDs?.contains($0.element.id) ?? true) &&
            (kind != .listening || $0.element.audio != nil)
        }.sorted { a, b in
            let ah = history[a.element.id], bh = history[b.element.id]
            let am = ah?.latestCorrect == false
            let bm = bh?.latestCorrect == false
            if am != bm { return am }
            let at = ah?.lastAttempt ?? .distantPast
            let bt = bh?.lastAttempt ?? .distantPast
            return at == bt ? a.offset < b.offset : at < bt
        }
        var cards = [NativeFocusedAssessmentCard]()
        for entry in candidates {
            let item = entry.element
            if kind.isRecordedSpeech || kind == .writtenRecall {
                cards.append(.init(item: item, kind: kind, options: []))
            } else {
                let alternatives = eligible.filter { $0.id != item.id }
                guard alternatives.count >= 2 else { continue }
                let offset = entry.offset % alternatives.count
                let rotated = Array(alternatives[offset...]) + Array(alternatives[..<offset])
                let display: (LessonItem) -> String = { kind == .vocabulary ? $0.polish : $0.english }
                var options = rotated.prefix(2).map(display)
                options.insert(display(item), at: entry.offset % 3)
                guard Set(options.map(normalized)).count == 3 else { continue }
                cards.append(.init(item: item, kind: kind, options: options))
            }
            if cards.count >= min(limit, max(1, min(candidateLimit, 482))) { break }
        }
        return cards
    }
}


/// Retest the original, already-introduced cards actually answered wrongly
/// in this round. Passive review, skipped cards and ungraded Speak are
/// never converted into errors; no new questions or distractors are generated.
enum NativeFocusedAssessmentRetry {
    static func cards(from original: [NativeFocusedAssessmentCard],
                      missedIDs: Set<String>, kind: NativeFocusedAssessmentKind) -> [NativeFocusedAssessmentCard] {
        guard !kind.isRecordedSpeech, !missedIDs.isEmpty else { return [] }
        var seen = Set<String>()
        return Array(original.filter { card in
            card.kind == kind && missedIDs.contains(card.id) &&
            card.correctOption != nil &&
            (kind == .writtenRecall ? card.options.isEmpty :
                (card.options.count == 3 && Set(card.options).count == 3 &&
                 card.options.filter { $0 == card.correctOption }.count == 1)) &&
            seen.insert(card.id).inserted
        }.prefix(NativeFocusedAssessmentQueue.batchLimit))
    }
}
