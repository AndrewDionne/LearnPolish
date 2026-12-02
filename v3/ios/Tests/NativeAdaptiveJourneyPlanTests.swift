import XCTest
@testable import PathToPolish

@MainActor final class NativeAdaptiveJourneyPlanTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let actor = UUID()

    private func event(_ id: String, _ kind: NativeFocusedAssessmentKind,
                       _ correct: Bool, _ seconds: TimeInterval) -> NativePracticeEvent {
        NativePracticeEvent(id: UUID(), actorID: actor, itemID: id, mode: kind.mode,
                            at: now.addingTimeInterval(seconds),
                            outcome: correct ? .understood : .needsPractice, evidence: kind.evidence)
    }

    func testSkillSpecificCooldownAndLaterCorrectRetest() {
        let ids: Set<String> = ["one", "two", "three"]
        let miss = event("one", .listening, false, -30)
        let read = event("one", .reading, true, -20)
        let key = NativeAdaptiveJourneyPlan.SkillKey(itemID: "one", kind: .listening)
        let reading = NativeAdaptiveJourneyPlan.SkillKey(itemID: "one", kind: .reading)
        var states = NativeAdaptiveJourneyPlan.dueStates(events: [miss, read], allowedIDs: ids, now: now)
        XCTAssertEqual(states[key]?.missed, true)
        XCTAssertGreaterThan(states[key]!.date, now)
        XCTAssertEqual(states[reading]?.missed, false)
        XCTAssertGreaterThan(states[reading]!.date, now)
        let later = [event("two", .reading, true, -10), event("three", .reading, true, -5)]
        states = NativeAdaptiveJourneyPlan.dueStates(events: [miss, read] + later, allowedIDs: ids, now: now)
        XCTAssertLessThanOrEqual(states[key]!.date, now)
        let corrected = event("one", .listening, true, -1)
        states = NativeAdaptiveJourneyPlan.dueStates(events: [miss, read] + later + [corrected], allowedIDs: ids, now: now)
        XCTAssertEqual(states[key]?.missed, false)
        XCTAssertGreaterThan(states[key]!.date, now)
    }

    func testSourcePrefixAndActualIntroductionProtectTargetsAndOptions() throws {
        let lesson = try XCTUnwrap(CatalogLoader.load().first { $0.id == "numbers_1-20" })
        let known = Array(lesson.items.prefix(5))
        let allowed = Array(known.prefix(3))
        let ids = Set(allowed.map(\.id))
        let records = Dictionary(uniqueKeysWithValues: known.map {
            ("speak:" + $0.id, PracticeRecord(attempts: 1))
        })
        let cards = NativeAdaptiveJourneyPlan.snapshot(lessons: [lesson], records: records,
            events: [], allowedIDs: ids, now: now)
        XCTAssertFalse(cards.isEmpty)
        XCTAssertLessThanOrEqual(cards.count, 2)
        XCTAssertEqual(Set(cards.map(\.id)).count, cards.count)
        for card in cards {
            XCTAssertTrue(ids.contains(card.id))
            XCTAssertTrue(card.options.allSatisfy { option in
                allowed.contains { card.kind == .vocabulary ? $0.polish == option : $0.english == option }
            })
        }
        XCTAssertTrue(NativeAdaptiveJourneyPlan.snapshot(lessons: [lesson], records: [:],
            events: [], allowedIDs: ids, now: now).isEmpty)
    }

    func testAdaptiveBudgetIsBoundedAndIgnoresUnscoredSpeech() {
        let ids: Set<String> = ["one"]
        let strong = (1...8).map { event("one", .reading, true, -Double($0)) }
        let weak = (1...8).map { event("one", .listening, false, -Double($0)) }
        let speech = NativePracticeEvent(id: UUID(), actorID: actor, itemID: "one",
            mode: .speak, at: now, outcome: .recorded, evidence: .pronunciationRecall)
        XCTAssertEqual(NativeAdaptiveJourneyPlan.insertionLimit(events: [], allowedIDs: ids, now: now), 2)
        XCTAssertEqual(NativeAdaptiveJourneyPlan.insertionLimit(events: strong + [speech], allowedIDs: ids, now: now), 1)
        XCTAssertEqual(NativeAdaptiveJourneyPlan.insertionLimit(events: weak + [speech], allowedIDs: ids, now: now), 4)
    }
    func testPacingUsesNewDistinctExposuresAndSurvivesSkippedBatch() {
        let ids: Set<String> = ["one", "two", "three", "four", "five"]
        let exposures = ["one": now.addingTimeInterval(-30),
                         "two": now.addingTimeInterval(-20),
                         "three": now.addingTimeInterval(-10)]
        XCTAssertEqual(NativeAdaptiveJourneyPlan.introductionBudget(events: [], allowedIDs: ids, now: now), 3)
        XCTAssertFalse(NativeAdaptiveJourneyPlan.shouldOffer(events: [],
            exposureTimes: exposures.filter { $0.key != "three" },
            allowedIDs: ids, lastPresented: nil, now: now, inline: true))
        XCTAssertTrue(NativeAdaptiveJourneyPlan.shouldOffer(events: [], exposureTimes: exposures,
            allowedIDs: ids, lastPresented: nil, now: now, inline: true))
        XCTAssertFalse(NativeAdaptiveJourneyPlan.shouldOffer(events: [], exposureTimes: exposures,
            allowedIDs: ids, lastPresented: now, now: now, inline: true))
        XCTAssertFalse(NativeAdaptiveJourneyPlan.shouldOffer(events: [], exposureTimes: exposures,
            allowedIDs: ids, lastPresented: now, now: now, inline: false))
        XCTAssertTrue(NativeAdaptiveJourneyPlan.shouldOffer(events: [], exposureTimes: exposures,
            allowedIDs: ids, lastPresented: now, now: now.addingTimeInterval(901), inline: false))
        let strong = ["one", "two", "three", "four"].enumerated().map {
            event($0.element, .reading, true, -Double($0.offset + 1))
        }
        let weak = ["one", "two", "three", "four"].enumerated().map {
            event($0.element, .listening, false, -Double($0.offset + 1))
        }
        XCTAssertEqual(NativeAdaptiveJourneyPlan.introductionBudget(events: strong, allowedIDs: ids, now: now), 5)
        XCTAssertEqual(NativeAdaptiveJourneyPlan.introductionBudget(events: weak, allowedIDs: ids, now: now), 2)
        XCTAssertEqual(NativeAdaptiveJourneyPlan.newIntroductions(events: strong,
            exposureTimes: exposures, allowedIDs: ids, after: nil, now: now), [])
    }

    func testOpenBookStudyCanSpaceMissedSkillRetestWithoutRecording() {
        let ids: Set<String> = ["one", "two", "three"]
        let wrong = event("one", .listening, false, -30)
        let key = NativeAdaptiveJourneyPlan.SkillKey(itemID: "one", kind: .listening)
        let times = ["two": now.addingTimeInterval(-20), "three": now.addingTimeInterval(-10)]
        let result = NativeAdaptiveJourneyPlan.dueStates(events: [wrong],
            allowedIDs: ids, now: now, exposureTimes: times)
        XCTAssertEqual(result[key]?.missed, true)
        XCTAssertLessThanOrEqual(result[key]!.date, now)
    }

    func testMissBecomesOpenBookReinforcementThenIndependentRetest() throws {
        let lesson = try XCTUnwrap(CatalogLoader.load().first { $0.id == "numbers_1-20" })
        let items = Array(lesson.items.prefix(4))
        let ids = Set(items.map(\.id))
        let target = try XCTUnwrap(items.first)
        let wrong = event(target.id, .listening, false, -1000)
        let key = NativeAdaptiveJourneyPlan.SkillKey(itemID: target.id, kind: .listening)
        let offered = NativeAdaptiveJourneyPlan.snapshot(lessons: [lesson], records: [:],
            events: [wrong], allowedIDs: ids, now: now, explicitIntroductions: ids)
        let remedial = try XCTUnwrap(offered.first { $0.id == target.id })
        XCTAssertEqual(remedial.kind, .listening)
        XCTAssertEqual(remedial.remedialMissID, wrong.id)
        let studies = [wrong.id.uuidString: now]
        let immediate = NativeAdaptiveJourneyPlan.dueStates(events: [wrong],
            allowedIDs: ids, now: now, remedialStudies: studies)
        XCTAssertGreaterThan(try XCTUnwrap(immediate[key]).date, now)
        XCTAssertNil(immediate[key]?.remedialMissID)
        let later = NativeAdaptiveJourneyPlan.snapshot(lessons: [lesson], records: [:],
            events: [wrong], allowedIDs: ids, now: now.addingTimeInterval(901),
            explicitIntroductions: ids, remedialStudies: studies)
        let retest = try XCTUnwrap(later.first { $0.id == target.id })
        XCTAssertEqual(retest.kind, .listening)
        XCTAssertNil(retest.remedialMissID)
        XCTAssertTrue(NativeAdaptiveRemediation.valid(studies, events: [wrong]))
        XCTAssertFalse(NativeAdaptiveRemediation.valid(studies, events: []))
        XCTAssertFalse(NativeAdaptiveRemediation.valid([wrong.id.uuidString: wrong.at.addingTimeInterval(-1)], events: [wrong]))
    }

    func testConfirmedRemedialStudyPersistsWithoutAnAnswerOrXP() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("learner.json")
        let learner = LocalLearningStore(storageURL: url)
        let item = try XCTUnwrap(learner.lessons.first { $0.id == "numbers_1-20" }?.items.first)
        XCTAssertTrue(learner.confirmOpenBookIntroduction(item))
        XCTAssertTrue(learner.recordAttempt(item: item, mode: .listen, understood: false, evidence: .listeningRecall))
        let miss = try XCTUnwrap(learner.profile.practiceJournal?.events.last)
        let attempts = learner.attempts
        let xp = learner.expedition.totalXP
        let card = NativeFocusedAssessmentCard(item: item, kind: .listening,
            options: [], remedialMissID: miss.id)
        let wrongKind = NativeFocusedAssessmentCard(item: item, kind: .reading,
            options: [], remedialMissID: miss.id)
        XCTAssertFalse(learner.confirmAdaptiveRemedialStudy(wrongKind))
        XCTAssertTrue(learner.confirmAdaptiveRemedialStudy(card))
        let reopened = LocalLearningStore(storageURL: url)
        XCTAssertNotNil(reopened.profile.adaptiveRemedialStudies?[miss.id.uuidString])
        XCTAssertEqual(reopened.attempts, attempts)
        XCTAssertEqual(reopened.expedition.totalXP, xp)
        XCTAssertEqual(reopened.record(for: item, mode: .listen).objectiveCorrect, 0)
        XCTAssertNoThrow(try reopened.makeLocalExport())
        XCTAssertTrue(reopened.recordAttempt(item: item, mode: .listen, understood: true, evidence: .listeningRecall))
        XCTAssertFalse(reopened.confirmAdaptiveRemedialStudy(card))
    }

    func testSpokenRecallIsBoundedAndDoesNotAlterObjectivePacing() throws {
        let lesson = try XCTUnwrap(CatalogLoader.load().first { $0.id == "numbers_1-20" })
        let items = Array(lesson.items.prefix(3))
        let ids = Set(items.map(\.id))
        let item = try XCTUnwrap(items.first)
        let id = item.id
        // Every objective skill was answered recently. There are no due
        // objective cards, but independent speaking is available.
        let history = items.flatMap { item in
            NativeAdaptiveJourneyPlan.objectiveKinds.map { event(item.id, $0, true, -60) }
        }
        let planned = NativeAdaptiveJourneyPlan.snapshot(lessons: [lesson], records: [:],
            events: history, allowedIDs: ids, now: now, explicitIntroductions: ids)
        XCTAssertEqual(planned.count, 1)
        XCTAssertEqual(planned.first?.kind, .spokenRecall)
        let recorded = items.map { item in
            NativePracticeEvent(id: UUID(), actorID: actor, itemID: item.id,
                mode: .speak, at: now, outcome: .recorded, evidence: .spokenRecall)
        }
        XCTAssertEqual(NativeAdaptiveJourneyPlan.insertionLimit(events: history + recorded,
            allowedIDs: ids, now: now), NativeAdaptiveJourneyPlan.insertionLimit(events: history,
            allowedIDs: ids, now: now))
        XCTAssertTrue(NativeAdaptiveJourneyPlan.snapshot(lessons: [lesson], records: [:],
            events: history + recorded, allowedIDs: ids, now: now, explicitIntroductions: ids).isEmpty)
        let states = NativeAdaptiveJourneyPlan.dueStates(events: recorded, allowedIDs: ids, now: now)
        XCTAssertNil(states[NativeAdaptiveJourneyPlan.SkillKey(itemID: id, kind: .spokenRecall)])
    }

    func testFreshRetrievalBatchMixesModalitiesInsteadOfRepeatingReading() throws {
        let lesson = try XCTUnwrap(CatalogLoader.load().first { $0.id == "numbers_1-20" })
        let ids = Set(lesson.items.prefix(5).map(\.id))
        let batch = NativeAdaptiveJourneyPlan.snapshot(lessons:[lesson],records:[:],
            events:[],allowedIDs:ids,now:now,explicitIntroductions:ids)
        XCTAssertEqual(batch.count,2)
        XCTAssertEqual(Set(batch.map(\.kind)),Set([.reading,.listening]))
        let recent = event(try XCTUnwrap(batch.first?.id),.reading,true,-30)
        let next = NativeAdaptiveJourneyPlan.snapshot(lessons:[lesson],records:[:],
            events:[recent],allowedIDs:ids,now:now,explicitIntroductions:ids)
        XCTAssertFalse(next.isEmpty)
        XCTAssertNotEqual(next.first?.kind,.reading)
    }

}
