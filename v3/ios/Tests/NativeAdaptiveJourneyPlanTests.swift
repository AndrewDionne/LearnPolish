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

}
