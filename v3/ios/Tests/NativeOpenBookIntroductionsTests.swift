import XCTest
@testable import PathToPolish

@MainActor final class NativeOpenBookIntroductionsTests: XCTestCase {
    func testConfirmedExposurePersistsWithoutAttemptGradeOrXP() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("learner.json")
        let learner = LocalLearningStore(storageURL: url)
        let lesson = try XCTUnwrap(learner.lessons.first { $0.id == "numbers_1-20" })
        let items = Array(lesson.items.prefix(3))
        XCTAssertEqual(items.count, 3)
        for item in items {
            XCTAssertTrue(learner.confirmOpenBookIntroduction(item))
        }
        XCTAssertEqual(learner.attempts, 0)
        XCTAssertEqual(learner.expedition.totalXP, 0)
        XCTAssertNil(learner.profile.practiceJournal)
        let saved = learner.profile.openBookIntroductions
        XCTAssertTrue(learner.confirmOpenBookIntroduction(items[0]))
        XCTAssertEqual(learner.profile.openBookIntroductions, saved)
        let reopened = LocalLearningStore(storageURL: url)
        XCTAssertNil(reopened.catalogError)
        XCTAssertEqual(reopened.openBookIntroducedIDs, Set(items.map(\.id)))
        let cards = NativeFocusedAssessmentQueue.snapshot(kind: .reading,
            lessons: [lesson], records: reopened.profile.records,
            explicitIntroductions: reopened.openBookIntroducedIDs)
        XCTAssertEqual(Set(cards.map(\.id)), Set(items.map(\.id)))
        XCTAssertTrue(reopened.recordAttempt(item: items[0], mode: .learn,
            understood: false, evidence: .readingRecall))
        XCTAssertEqual(reopened.record(for: items[0], mode: .learn).objectiveCorrect, 0)
        XCTAssertNoThrow(try reopened.makeLocalExport())
    }

    func testUnknownAndAlteredSourceCannotBecomeIntroduced() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let learner = LocalLearningStore(storageURL: folder.appendingPathComponent("learner.json"))
        let item = try XCTUnwrap(learner.lessons.first { $0.id == "numbers_1-20" }?.items.first)
        let altered = LessonItem(id: item.id, polish: item.polish, english: "Altered meaning",
            pronunciation: item.pronunciation, audio: item.audio, soundGroupId: item.soundGroupId,
            soundFocus: item.soundFocus, referenceReview: item.referenceReview,
            comprehension: item.comprehension, pronunciationSegments: item.pronunciationSegments)
        XCTAssertFalse(learner.confirmOpenBookIntroduction(altered))
        XCTAssertTrue(learner.openBookIntroducedIDs.isEmpty)
        XCTAssertFalse(NativeOpenBookIntroductions.valid(["unknown": Date()], lessons: learner.lessons))
        XCTAssertFalse(learner.recordAttempt(item: item, mode: .learn, understood: true,
            evidence: .readingRecall))
    }

    func testMergeRetainsEarliestConfirmationWithoutCreatingAttempts() {
        let a = Date(timeIntervalSince1970: 100)
        let b = Date(timeIntervalSince1970: 200)
        XCTAssertNil(NativeOpenBookIntroductions.merged(nil, nil))
        XCTAssertEqual(NativeOpenBookIntroductions.merged(["one": b], ["one": a, "two": b]),
                       ["one": a, "two": b])
    }
    func testForwardJourneyUsesExposureNotQuizCompletionOrOptionalRevisit() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("learner.json")
        let learner = LocalLearningStore(storageURL: url)
        let journey = try XCTUnwrap(learner.unifiedJourney)
        let first = try XCTUnwrap(journey.nodes.first)
        XCTAssertEqual(learner.adaptiveJourneyNextNode?.id, first.id)
        let second = journey.nodes[1]
        let laterID = try XCTUnwrap(second.sourceIDs.first)
        let later = try XCTUnwrap(learner.lessons.flatMap(\.items).first { $0.id == laterID })
        XCTAssertTrue(learner.confirmOpenBookIntroduction(later))
        XCTAssertEqual(learner.adaptiveJourneyNextNode?.id, first.id)
        let firstItems = try first.sourceIDs.map { id in
            try XCTUnwrap(learner.lessons.flatMap(\.items).first { $0.id == id })
        }
        for item in firstItems { XCTAssertTrue(learner.confirmOpenBookIntroduction(item)) }
        XCTAssertEqual(learner.adaptiveJourneyNextNode?.id, second.id)
        XCTAssertEqual(learner.adaptiveJourneyCoveredCount, 1)
        XCTAssertEqual(learner.attempts, 0)
        let tested = try XCTUnwrap(firstItems.first)
        XCTAssertTrue(learner.recordAttempt(item: tested, mode: .learn,
            understood: false, evidence: .readingRecall))
        XCTAssertEqual(learner.adaptiveJourneyNextNode?.id, second.id)
        let reopened = LocalLearningStore(storageURL: url)
        XCTAssertEqual(reopened.adaptiveJourneyNextNode?.id, second.id)
        XCTAssertEqual(reopened.adaptiveJourneyCoveredCount, 1)
        XCTAssertNoThrow(try reopened.makeLocalExport())
    }

    func testAdaptivePresentationIsDurableButNotAnAttempt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("learner.json")
        let learner = LocalLearningStore(storageURL: url)
        let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        XCTAssertTrue(learner.markAdaptiveInsertionPresented(at: now))
        let reopened = LocalLearningStore(storageURL: url)
        XCTAssertEqual(reopened.profile.adaptiveLastInsertionAt, now)
        XCTAssertNil(reopened.profile.practiceJournal)
        XCTAssertEqual(reopened.attempts, 0)
        XCTAssertEqual(reopened.expedition.totalXP, 0)
        XCTAssertNoThrow(try reopened.makeLocalExport())
    }

    func testProgressReflectsIntroductionsWithoutInventingAssessment() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let learner = LocalLearningStore(storageURL:folder.appendingPathComponent("learner.json"))
        let journey = try XCTUnwrap(learner.unifiedJourney)
        let core = try XCTUnwrap(learner.coreJourney)
        let chapter = try XCTUnwrap(journey.chapters.first)
        let node = try XCTUnwrap(chapter.nodes.first)
        let items = try Set(node.sourceIDs).map { id in
            try XCTUnwrap(learner.lessons.flatMap(\.items).first { $0.id == id })
        }
        for item in items { XCTAssertTrue(learner.confirmOpenBookIntroduction(item)) }
        let covered = NativeAdaptiveJourneyPlan.coverage(node,journey:journey,
            guided:learner.guidedFoundations,core:core,records:learner.profile.records,
            explicitIntroductions:learner.openBookIntroducedIDs)
        XCTAssertTrue(covered.complete)
        XCTAssertEqual(NativeLearningProgressSnapshot.introducedVocabulary(lessons:learner.lessons,
            records:learner.profile.records,explicitIntroductions:learner.openBookIntroducedIDs),items.count)
        XCTAssertNil(NativeFocusedAssessmentSummary.results(kind:.reading,
            events:learner.profile.practiceJournal?.events ?? []))
        XCTAssertEqual(learner.attempts,0)
        XCTAssertEqual(learner.expedition.totalXP,0)
        let item = try XCTUnwrap(items.first)
        XCTAssertTrue(learner.recordAttempt(item:item,mode:.learn,understood:false,evidence:.readingRecall))
        XCTAssertEqual(NativeAdaptiveRemediation.latestMisses(events:learner.profile.practiceJournal?.events ?? []).count,1)
        XCTAssertEqual(learner.adaptiveJourneyCoveredCount,1)
    }

}
