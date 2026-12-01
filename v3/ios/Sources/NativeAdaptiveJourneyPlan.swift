import Foundation

/// A forward-journey insertion planner, not a second progress ledger.
/// Only original, introduced vocabulary and actual skill-specific journal
/// answers are used. Existing focused tests can still be opened voluntarily.
enum NativeAdaptiveJourneyPlan {
    static let objectiveKinds: [NativeFocusedAssessmentKind] = [.reading, .listening, .vocabulary]
    private static let intervals = [1, 3, 7, 14, 30, 60, 90]
    private static let retryDelay: TimeInterval = 15 * 60

    struct SkillKey: Hashable {
        let itemID: String
        let kind: NativeFocusedAssessmentKind
    }

    struct Due: Equatable {
        let date: Date
        let missed: Bool
        let neverTested: Bool
    }

    /// Introduction completion is separate from objective proficiency.
    /// A legacy guided recap or a missed retrieval never moves this
    /// source-order cursor backward. Non-vocabulary source activities
    /// retain their existing authentic attempt requirements.
    static func nextNode(journey: NativeUnifiedJourney,
                         guided: [GuidedFoundationStep], core: CoreJourney,
                         records: [String: PracticeRecord],
                         explicitIntroductions: Set<String>) -> NativeUnifiedJourneyNode? {
        journey.nodes.first { node in
            switch node.route {
            case .guided:
                return node.sourceIDs.contains {
                    !NativeOpenBookIntroductions.contains($0, records: records,
                                                         explicitIDs: explicitIntroductions)
                }
            case .lesson(let id):
                if let lesson = core.ordered.first(where: { $0.id == id }),
                   lesson.kind == "vocabulary", lesson.microDialogues?.isEmpty != false {
                    return node.sourceIDs.contains {
                        !NativeOpenBookIntroductions.contains($0, records: records,
                                                             explicitIDs: explicitIntroductions)
                    }
                }
                return !journey.progress(node, guided: guided, core: core, records: records).complete
            default:
                return false
            }
        }
    }

    /// Keep the fixed curriculum order and omit voluntarily visited future
    /// nodes from the automatic insertion pool. A duplicated source ID is
    /// eligible once its first occurrence is in the current prefix.
    static func allowedIDs(journey: NativeUnifiedJourney,
                           guided: [GuidedFoundationStep], core: CoreJourney,
                           records: [String: PracticeRecord],
                           explicitIntroductions: Set<String> = []) -> Set<String> {
        let nodes = journey.nodes
        let pending = nextNode(journey: journey, guided: guided, core: core, records: records,
                               explicitIntroductions: explicitIntroductions)
        let index = pending.flatMap { next in nodes.firstIndex { $0.id == next.id } } ?? nodes.count
        return Set(nodes.prefix(min(index + 1, nodes.count)).flatMap(\.sourceIDs))
    }

    /// The learner's latest genuine answer drives the next interval for
    /// that skill only. A miss can return after other real attempts, or a
    /// short elapsed interval; a skip/recording is not a failed answer.
    static func dueStates(events: [NativePracticeEvent],
                          allowedIDs: Set<String>, now: Date) -> [SkillKey: Due] {
        let ordered = events.filter { $0.at <= now }.sorted(by: NativePracticeJournal.eventOrder)
        var streaks = [SkillKey: Int]()
        var latest = [SkillKey: (index: Int, date: Date, missed: Bool)]()
        for (index, event) in ordered.enumerated() {
            guard allowedIDs.contains(event.itemID),
                  let kind = objectiveKinds.first(where: { $0.evidence == event.evidence && $0.mode == event.mode }),
                  event.outcome == .understood || event.outcome == .needsPractice else { continue }
            let key = SkillKey(itemID: event.itemID, kind: kind)
            let success = event.outcome == .understood
            streaks[key] = success ? min((streaks[key] ?? 0) + 1, intervals.count) : 0
            latest[key] = (index, event.at, !success)
        }
        var result = [SkillKey: Due]()
        for (key, entry) in latest {
            if entry.missed {
                let intervening = ordered.suffix(from: entry.index + 1).filter {
                    $0.itemID != key.itemID
                }.prefix(2).count
                let eligible = intervening >= 2 ? entry.date : entry.date.addingTimeInterval(retryDelay)
                result[key] = Due(date: eligible, missed: true, neverTested: false)
            } else {
                let level = max(1, streaks[key] ?? 1)
                result[key] = Due(date: entry.date.addingTimeInterval(Double(intervals[level - 1]) * 86_400),
                                  missed: false, neverTested: false)
            }
        }
        return result
    }

    /// Initial engineering heuristic, not a pass mark: vary the number of
    /// retrieval cards inserted at a journey boundary. Always keep a bounded
    /// batch so a difficult word cannot block the next authored activity.
    static func insertionLimit(events: [NativePracticeEvent], allowedIDs: Set<String>,
                               now: Date) -> Int {
        let recent = events.filter { event in
            allowedIDs.contains(event.itemID) && event.at <= now &&
            objectiveKinds.contains { $0.evidence == event.evidence && $0.mode == event.mode } &&
            (event.outcome == .understood || event.outcome == .needsPractice)
        }.sorted(by: NativePracticeJournal.eventOrder).suffix(8)
        guard recent.count >= 4 else { return 2 }
        let misses = recent.filter { $0.outcome == .needsPractice }.count
        if misses * 2 >= recent.count { return 4 }
        if misses == 0 { return 1 }
        return 2
    }

    /// A snapshot is frozen by the caller for one insertion. At most one
    /// card per source item per insertion, with age-based priority among
    /// due skills. Never select not-yet-due successful skills just to fill.
    static func snapshot(lessons: [Lesson], records: [String: PracticeRecord],
                         events: [NativePracticeEvent], allowedIDs: Set<String>,
                         now: Date, explicitIntroductions: Set<String> = []) -> [NativeFocusedAssessmentCard] {
        let states = dueStates(events: events, allowedIDs: allowedIDs, now: now)
        let limit = insertionLimit(events: events, allowedIDs: allowedIDs, now: now)
        var candidates: [(card: NativeFocusedAssessmentCard, due: Due, order: Int)] = []
        for (order, kind) in objectiveKinds.enumerated() {
            let targets = allowedIDs.filter { id in
                guard let state = states[SkillKey(itemID: id, kind: kind)] else { return true }
                return state.date <= now
            }
            let cards = NativeFocusedAssessmentQueue.snapshot(
                kind: kind, lessons: lessons, records: records, limit: 482,
                events: events, allowedIDs: allowedIDs, targetIDs: Set(targets),
                explicitIntroductions: explicitIntroductions, candidateLimit: 482)
            for card in cards {
                let due = states[SkillKey(itemID: card.id, kind: kind)] ??
                    Due(date: .distantPast, missed: false, neverTested: true)
                candidates.append((card, due, order))
            }
        }
        let ranked = candidates.sorted { a, b in
            // Due work precedes untested skills; oldest due first to avoid
            // a single recent miss starving genuinely overdue reviews.
            if a.due.neverTested != b.due.neverTested { return !a.due.neverTested }
            if a.due.date != b.due.date { return a.due.date < b.due.date }
            if a.due.missed != b.due.missed { return a.due.missed }
            if a.card.id != b.card.id { return a.card.id < b.card.id }
            return a.order < b.order
        }
        var seen = Set<String>()
        return Array(ranked.filter { seen.insert($0.card.id).inserted }.prefix(limit).map(\.card))
    }
}
