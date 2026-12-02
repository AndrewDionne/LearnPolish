import Foundation

/// A forward-journey insertion planner, not a second progress ledger.
/// Only original, introduced vocabulary and actual skill-specific journal
/// answers are used. Existing focused tests can still be opened voluntarily.
enum NativeAdaptiveJourneyPlan {
    static let objectiveKinds: [NativeFocusedAssessmentKind] = [.reading, .listening, .vocabulary, .writtenRecall]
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
        var remedialMissID: UUID? = nil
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
            !coverage(node, journey:journey, guided:guided, core:core,
                records:records, explicitIntroductions:explicitIntroductions).complete
        }
    }

    /// The same definition drives the forward cursor, Library and Progress.
    /// Coverage is study, not assessed skill or XP.
    static func coverage(_ node: NativeUnifiedJourneyNode, journey: NativeUnifiedJourney,
                         guided: [GuidedFoundationStep], core: CoreJourney,
                         records: [String: PracticeRecord],
                         explicitIntroductions: Set<String>) -> NativeUnifiedJourneyProgress {
        let introductionBased: Bool
        switch node.route {
        case .guided:
            introductionBased = true
        case .lesson(let id):
            let lesson = core.ordered.first { $0.id == id }
            introductionBased = lesson?.kind == "vocabulary" && lesson?.microDialogues?.isEmpty != false
        default:
            return .init(practised:0,required:0)
        }
        if introductionBased {
            let ids = Set(node.sourceIDs)
            return .init(practised:ids.filter {
                NativeOpenBookIntroductions.contains($0,records:records,explicitIDs:explicitIntroductions)
            }.count,required:ids.count)
        }
        return journey.progress(node,guided:guided,core:core,records:records)
    }

    static func coverage(_ chapter: NativeUnifiedJourneyChapter, journey: NativeUnifiedJourney,
                         guided: [GuidedFoundationStep], core: CoreJourney,
                         records: [String: PracticeRecord],
                         explicitIntroductions: Set<String>) -> (covered: Int, started: Int) {
        let states = chapter.nodes.map {
            coverage($0,journey:journey,guided:guided,core:core,
                records:records,explicitIntroductions:explicitIntroductions)
        }
        return (states.filter(\.complete).count,states.filter(\.started).count)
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
                          allowedIDs: Set<String>, now: Date,
                          exposureTimes: [String: Date] = [:],
                          remedialStudies: [String: Date] = [:]) -> [SkillKey: Due] {
        let ordered = events.filter { $0.at <= now }.sorted(by: NativePracticeJournal.eventOrder)
        var streaks = [SkillKey: Int]()
        var latest = [SkillKey: (index: Int, date: Date, missed: Bool, id: UUID)]()
        for (index, event) in ordered.enumerated() {
            guard allowedIDs.contains(event.itemID),
                  let kind = objectiveKinds.first(where: { $0.evidence == event.evidence && $0.mode == event.mode }),
                  event.outcome == .understood || event.outcome == .needsPractice else { continue }
            let key = SkillKey(itemID: event.itemID, kind: kind)
            let success = event.outcome == .understood
            streaks[key] = success ? min((streaks[key] ?? 0) + 1, intervals.count) : 0
            latest[key] = (index, event.at, !success, event.id)
        }
        var result = [SkillKey: Due]()
        for (key, entry) in latest {
            if entry.missed {
                // After a miss, insert open-book reinforcement once; after
                // confirmed study, space the independent retest from study
                // rather than from the original wrong answer.
                let studied = remedialStudies[entry.id.uuidString].flatMap {
                    ($0 >= entry.date && $0 <= now) ? $0 : nil
                }
                let anchor = studied ?? entry.date
                var intervening = Set(ordered.suffix(from: entry.index + 1).filter {
                    $0.itemID != key.itemID && allowedIDs.contains($0.itemID) &&
                    (studied == nil || $0.at > anchor)
                }.map(\.itemID))
                intervening.formUnion(exposureTimes.filter {
                    $0.key != key.itemID && allowedIDs.contains($0.key) &&
                    $0.value > anchor && $0.value <= now
                }.keys)
                let eligible = intervening.count >= 2 ? anchor : anchor.addingTimeInterval(retryDelay)
                result[key] = Due(date: eligible, missed: true, neverTested: false,
                                  remedialMissID: studied == nil ? entry.id : nil)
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

    /// First-contact cadence is an adjustable engineering heuristic, never
    /// a universal pass threshold. Sparse evidence starts at three new
    /// items; weak recent retrieval increases practice, strong reduces it.
    static func introductionBudget(events: [NativePracticeEvent], allowedIDs: Set<String>,
                                   now: Date) -> Int {
        let recent = events.filter { event in
            allowedIDs.contains(event.itemID) && event.at <= now &&
            objectiveKinds.contains { $0.evidence == event.evidence && $0.mode == event.mode } &&
            (event.outcome == .understood || event.outcome == .needsPractice)
        }.sorted(by: NativePracticeJournal.eventOrder).suffix(8)
        guard Set(recent.map(\.itemID)).count >= 3, recent.count >= 4 else { return 3 }
        let misses = recent.filter { $0.outcome == .needsPractice }.count
        if misses * 2 >= recent.count { return 2 }
        if misses == 0 { return 5 }
        return 3
    }

    /// Count distinct actual first exposures, not repeated microphone
    /// takes, optional revisits, tests, or merely opening a source card.
    static func newIntroductions(events: [NativePracticeEvent], exposureTimes: [String: Date],
                                 allowedIDs: Set<String>, after: Date?, now: Date) -> Set<String> {
        var first = exposureTimes.filter { allowedIDs.contains($0.key) && $0.value <= now }
        for event in events where allowedIDs.contains(event.itemID) && event.at <= now &&
            (event.mode == .learn || event.mode == .speak) && event.evidence?.isFocusedRecall != true {
            first[event.itemID] = min(first[event.itemID] ?? event.at, event.at)
        }
        let latestAnswer = events.filter { event in
            allowedIDs.contains(event.itemID) && event.at <= now &&
            objectiveKinds.contains { $0.evidence == event.evidence && $0.mode == event.mode } &&
            (event.outcome == .understood || event.outcome == .needsPractice)
        }.map(\.at).max()
        let previous = [after, latestAnswer].compactMap { $0 }.filter { $0 <= now }.max()
        return Set(first.filter { entry in previous.map { entry.value > $0 } ?? true }.keys)
    }

    /// Inline checks wait for the adaptive exposure budget. A boundary
    /// can also offer older due/untested work after a break; a skipped
    /// batch is presentation metadata, not success, and cannot loop.
    static func shouldOffer(events: [NativePracticeEvent], exposureTimes: [String: Date],
                            allowedIDs: Set<String>, lastPresented: Date?, now: Date,
                            inline: Bool) -> Bool {
        let count = newIntroductions(events: events, exposureTimes: exposureTimes,
                                     allowedIDs: allowedIDs, after: lastPresented, now: now).count
        if count >= introductionBudget(events: events, allowedIDs: allowedIDs, now: now) { return true }
        guard !inline else { return false }
        guard let lastPresented, lastPresented <= now else { return true }
        return now.timeIntervalSince(lastPresented) >= retryDelay
    }

    /// A snapshot is frozen by the caller for one insertion. At most one
    /// card per source item per insertion, with age-based priority among
    /// due skills. Never select not-yet-due successful skills just to fill.
    static func snapshot(lessons: [Lesson], records: [String: PracticeRecord],
                         events: [NativePracticeEvent], allowedIDs: Set<String>,
                         now: Date, explicitIntroductions: Set<String> = [],
                         exposureTimes: [String: Date] = [:],
                         remedialStudies: [String: Date] = [:]) -> [NativeFocusedAssessmentCard] {
        let states = dueStates(events: events, allowedIDs: allowedIDs, now: now,
                               exposureTimes: exposureTimes, remedialStudies: remedialStudies)
        let limit = insertionLimit(events: events, allowedIDs: allowedIDs, now: now)
        var candidates: [(card: NativeFocusedAssessmentCard, due: Due, order: Int)] = []
        // Unaided production follows a successful recognition/comprehension
        // event, or is revisited after its own genuine earlier attempt.
        let recognised = Set(events.filter {
            $0.at <= now && $0.outcome == .understood &&
            [.vocabularyRecall, .readingRecall, .listeningRecall].contains($0.evidence)
        }.map(\.itemID))
        for (order, kind) in objectiveKinds.enumerated() {
            let targets = allowedIDs.filter { id in
                let state = states[SkillKey(itemID: id, kind: kind)]
                if kind == .writtenRecall, state == nil, !recognised.contains(id) { return false }
                guard let state else { return true }
                return state.date <= now
            }
            let cards = NativeFocusedAssessmentQueue.snapshot(
                kind: kind, lessons: lessons, records: records, limit: 482,
                events: events, allowedIDs: allowedIDs, targetIDs: Set(targets),
                explicitIntroductions: explicitIntroductions, candidateLimit: 482)
            for card in cards {
                let due = states[SkillKey(itemID: card.id, kind: kind)] ??
                    Due(date: .distantPast, missed: false, neverTested: true)
                var presentation = card
                presentation.remedialMissID = due.remedialMissID
                candidates.append((presentation, due, order))
            }
        }
        // Spoken retrieval is real practice, not evidence of correctness.
        // Offer at most one per batch, after a known successful retrieval.
        // The one-day repeat interval is a practice cadence, not mastery.
        let spoken = NativeFocusedAssessmentSummary.byItem(kind: .spokenRecall, events: events.filter { $0.at <= now })
        let spokenTargets = allowedIDs.intersection(recognised).filter { id in
            guard let last = spoken[id]?.lastAttempt else { return true }
            return now.timeIntervalSince(last) >= 86_400
        }
        let spokenCards = NativeFocusedAssessmentQueue.snapshot(kind: .spokenRecall,
            lessons: lessons, records: records, limit: 482, events: events,
            allowedIDs: allowedIDs, targetIDs: Set(spokenTargets),
            explicitIntroductions: explicitIntroductions, candidateLimit: 482)
        // Preserve priority for a due missed skill. Speech competes with
        // untested objective cards for the remaining bounded slots.
        for card in spokenCards {
            let last = spoken[card.id]?.lastAttempt
            let due = Due(date: last?.addingTimeInterval(86_400) ?? .distantPast,
                          missed: false, neverTested: last == nil)
            candidates.append((card, due, objectiveKinds.count))
        }
        // Give neglected modalities a chance when first-time checks compete.
        // Never displace a due objective review simply to diversify a batch.
        let kinds = objectiveKinds + [.spokenRecall]
        var lastPractised: [NativeFocusedAssessmentKind:Date] = [:]
        for event in events where event.at <= now && allowedIDs.contains(event.itemID) {
            guard let kind = kinds.first(where: { $0.evidence == event.evidence && $0.mode == event.mode }),
                  kind == .spokenRecall ? event.outcome == .recorded :
                    (event.outcome == .understood || event.outcome == .needsPractice) else { continue }
            lastPractised[kind] = max(lastPractised[kind] ?? .distantPast,event.at)
        }
        let sourceOrder = Dictionary(lessons.flatMap(\.items).enumerated().map { ($0.element.id,$0.offset) },
                                     uniquingKeysWith: min)
        var seen = Set<String>()
        var chosen: [NativeFocusedAssessmentCard] = []
        var chosenKinds = Set<NativeFocusedAssessmentKind>()
        var speechChosen = false
        var remaining = candidates
        func precedes(_ a:(card:NativeFocusedAssessmentCard,due:Due,order:Int),
                      _ b:(card:NativeFocusedAssessmentCard,due:Due,order:Int)) -> Bool {
            if a.due.neverTested != b.due.neverTested { return !a.due.neverTested }
            if a.due.date != b.due.date { return a.due.date < b.due.date }
            if a.due.missed != b.due.missed { return a.due.missed }
            // In equally eligible first-time work, rotate toward a modality
            // not used in this batch, then the least recently practised.
            if a.due.neverTested && b.due.neverTested {
                let usedA = chosenKinds.contains(a.card.kind)
                let usedB = chosenKinds.contains(b.card.kind)
                if usedA != usedB { return !usedA }
                let lastA = lastPractised[a.card.kind] ?? .distantPast
                let lastB = lastPractised[b.card.kind] ?? .distantPast
                if lastA != lastB { return lastA < lastB }
                if a.order != b.order { return a.order < b.order }
            }
            let indexA = sourceOrder[a.card.id] ?? Int.max
            let indexB = sourceOrder[b.card.id] ?? Int.max
            if indexA != indexB { return indexA < indexB }
            if a.card.id != b.card.id { return a.card.id < b.card.id }
            return a.order < b.order
        }
        while chosen.count < limit {
            remaining.removeAll { seen.contains($0.card.id) ||
                (speechChosen && $0.card.kind == .spokenRecall) }
            guard let best = remaining.indices.min(by: { precedes(remaining[$0],remaining[$1]) }) else { break }
            let candidate = remaining.remove(at:best)
            seen.insert(candidate.card.id)
            chosenKinds.insert(candidate.card.kind)
            chosen.append(candidate.card)
            if candidate.card.kind == .spokenRecall { speechChosen = true }
        }
        return chosen
    }
}
