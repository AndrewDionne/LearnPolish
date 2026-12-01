import XCTest
@testable import PathToPolish

@MainActor final class NativeFocusedAssessmentTests: XCTestCase {
    private func vocabulary() throws -> Lesson {
        try XCTUnwrap(CatalogLoader.load().first { $0.id == "numbers_1-20" })
    }

    private func introduced(_ items: [LessonItem]) -> [String: PracticeRecord] {
        Dictionary(uniqueKeysWithValues: items.map {
            ("speak:" + $0.id, PracticeRecord(attempts: 1))
        })
    }

    private func queue(_ kind: NativeFocusedAssessmentKind, lesson: Lesson,
                       known: [LessonItem], limit: Int = 8) -> [NativeFocusedAssessmentCard] {
        NativeFocusedAssessmentQueue.snapshot(kind: kind, lessons: [lesson],
                                              records: introduced(known), limit: limit)
    }

    func testNoUnintroducedItemsOrDistractorsAndNoInventedAnswers() throws {
        let lesson = try vocabulary()
        let known = Array(lesson.items.prefix(5))
        for kind in NativeFocusedAssessmentKind.allCases {
            XCTAssertTrue(queue(kind, lesson: lesson, known: []).isEmpty)
            let cards = queue(kind, lesson: lesson, known: known)
            XCTAssertFalse(cards.isEmpty)
            XCTAssertTrue(cards.allSatisfy { card in known.contains { $0.id == card.id } })
            for card in cards {
                if kind.isRecordedSpeech {
                    XCTAssertTrue(card.options.isEmpty)
                    XCTAssertNil(card.correctOption)
                    XCTAssertNotNil(card.item.audio)
                } else if kind == .writtenRecall {
                    XCTAssertTrue(card.options.isEmpty)
                    XCTAssertEqual(card.correctOption, card.item.polish)
                } else {
                    XCTAssertEqual(card.options.count, 3)
                    XCTAssertEqual(Set(card.options).count, 3)
                    XCTAssertEqual(card.options.filter { $0 == card.correctOption }.count, 1)
                    for option in card.options {
                        XCTAssertTrue(known.contains {
                            kind == .vocabulary ? $0.polish == option : $0.english == option
                        })
                    }
                }
                if kind == .listening {
                    XCTAssertNil(card.prompt)
                    XCTAssertNotNil(card.item.audio)
                } else if kind == .vocabulary || kind == .writtenRecall || kind == .spokenRecall {
                    XCTAssertEqual(card.prompt, card.item.english)
                } else {
                    XCTAssertEqual(card.prompt, card.item.polish)
                }
            }
        }
    }

    func testQueueBoundedAndInsufficientChoicePoolAbstains() throws {
        let lesson = try vocabulary()
        let two = Array(lesson.items.prefix(2))
        for kind in [NativeFocusedAssessmentKind.vocabulary, .reading, .listening] {
            XCTAssertTrue(queue(kind, lesson: lesson, known: two).isEmpty)
        }
        XCTAssertFalse(queue(.pronunciation, lesson: lesson, known: two).isEmpty)
        XCTAssertFalse(queue(.writtenRecall, lesson: lesson, known: two).isEmpty)
        let known = lesson.items
        let first = queue(.reading, lesson: lesson, known: known, limit: 200)
        let second = queue(.reading, lesson: lesson, known: known, limit: 200)
        XCTAssertEqual(first.count, NativeFocusedAssessmentQueue.batchLimit)
        XCTAssertEqual(first.map(\.id), second.map(\.id))
        XCTAssertEqual(first.map(\.options), second.map(\.options))
        XCTAssertTrue(queue(.reading, lesson: lesson, known: known, limit: 0).isEmpty)
    }

    func testFocusedRecallJournalEvidencePersistsAndReprojects() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("learner.json")
        let learner = LocalLearningStore(storageURL: path)
        let lesson = try XCTUnwrap(learner.lessons.first { $0.id == "numbers_1-20" })
        let item = try XCTUnwrap(lesson.items.first { $0.audio != nil && $0.referenceReview != "practice_only" })
        // A test is not a first-contact learning event, even if a caller bypasses the menu.
        XCTAssertFalse(learner.recordAttempt(item: item, mode: .learn, understood: true, evidence: .vocabularyRecall))
        XCTAssertFalse(learner.recordAttempt(item: item, mode: .learn, understood: true, evidence: .readingRecall))
        XCTAssertFalse(learner.recordAttempt(item: item, mode: .listen, understood: true, evidence: .listeningRecall))
        XCTAssertTrue(learner.recordAttempt(item: item, mode: .speak, understood: nil))
        let altered = LessonItem(id: item.id, polish: item.polish, english: "Altered meaning",
            pronunciation: item.pronunciation, audio: item.audio, soundGroupId: item.soundGroupId,
            soundFocus: item.soundFocus, referenceReview: item.referenceReview,
            comprehension: item.comprehension, pronunciationSegments: item.pronunciationSegments)
        XCTAssertFalse(learner.recordAttempt(item: altered, mode: .learn, understood: true, evidence: .readingRecall))
        XCTAssertTrue(learner.recordAttempt(item: item, mode: .learn, understood: true, evidence: .vocabularyRecall))
        XCTAssertTrue(learner.recordAttempt(item: item, mode: .learn, understood: false, evidence: .readingRecall))
        XCTAssertTrue(learner.recordAttempt(item: item, mode: .listen, understood: true, evidence: .listeningRecall))
        XCTAssertFalse(learner.recordAttempt(item: item, mode: .speak, understood: true, evidence: .listeningRecall))
        XCTAssertFalse(learner.recordAttempt(item: item, mode: .listen, understood: nil, evidence: .listeningRecall))
        XCTAssertFalse(learner.recordAttempt(item: item, mode: .learn, understood: true, evidence: .listeningRecall))
        let reopened = LocalLearningStore(storageURL: path)
        XCTAssertNil(reopened.catalogError)
        XCTAssertEqual(reopened.record(for: item, mode: .learn).objectiveAttempts, 2)
        XCTAssertEqual(reopened.record(for: item, mode: .learn).objectiveCorrect, 1)
        XCTAssertEqual(reopened.record(for: item, mode: .listen).objectiveAttempts, 1)
        XCTAssertEqual(reopened.record(for: item, mode: .listen).objectiveCorrect, 1)
        XCTAssertNil(reopened.record(for: item, mode: .speak).objectiveAttempts)
        let journal = try XCTUnwrap(reopened.profile.practiceJournal)
        XCTAssertEqual(journal.events.compactMap(\.evidence), [.vocabularyRecall, .readingRecall, .listeningRecall])
        let projected = try journal.projectedRecords(lessons: reopened.lessons)
        XCTAssertEqual(projected["listen:" + item.id]?.objectiveCorrect, 1)
        XCTAssertEqual(projected["learn:" + item.id]?.objectiveAttempts, 2)
        XCTAssertNoThrow(try reopened.makeLocalExport())
        XCTAssertEqual(NativeFocusedAssessmentSummary.results(kind: .vocabulary, events: journal.events)?.correct, 1)
        XCTAssertEqual(NativeFocusedAssessmentSummary.results(kind: .reading, events: journal.events)?.correct, 0)
        XCTAssertEqual(NativeFocusedAssessmentSummary.results(kind: .listening, events: journal.events)?.answered, 1)
        XCTAssertNil(NativeFocusedAssessmentSummary.results(kind: .pronunciation, events: journal.events))
        XCTAssertNil(NativeFocusedAssessmentSummary.results(kind: .reading, events: []))
        let prioritized = NativeFocusedAssessmentQueue.snapshot(kind: .reading,
            lessons: [lesson], records: introduced(Array(lesson.items.prefix(5))),
            events: journal.events)
        XCTAssertEqual(prioritized.first?.id, item.id)
    }
    func testFocusedPronunciationHistoryIsExplicitAndNeverAnObjectiveScore() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("learner.json")
        let learner = LocalLearningStore(storageURL: path)
        let lesson = try XCTUnwrap(learner.lessons.first { $0.id == "numbers_1-20" })
        let items = Array(lesson.items.filter { $0.audio != nil && $0.referenceReview != "practice_only" }.prefix(3))
        XCTAssertEqual(items.count, 3)
        let first = try XCTUnwrap(items.first)
        XCTAssertFalse(learner.recordAttempt(item: first, mode: .speak, understood: nil, evidence: .pronunciationRecall))
        for item in items {
            XCTAssertTrue(learner.recordAttempt(item: item, mode: .speak, understood: nil))
        }
        let initialEvents = learner.profile.practiceJournal?.events ?? []
        XCTAssertNil(NativeFocusedAssessmentSummary.results(kind: .pronunciation, events: initialEvents))
        let initial = NativeFocusedAssessmentQueue.snapshot(kind: .pronunciation, lessons: [lesson],
            records: learner.profile.records, events: initialEvents)
        XCTAssertEqual(initial.first?.id, first.id)
        XCTAssertFalse(learner.recordAttempt(item: first, mode: .learn, understood: true, evidence: .pronunciationRecall))
        XCTAssertFalse(learner.recordAttempt(item: first, mode: .speak, understood: true, evidence: .pronunciationRecall))
        XCTAssertTrue(learner.recordAttempt(item: first, mode: .speak, understood: nil, evidence: .pronunciationRecall))
        let reopened = LocalLearningStore(storageURL: path)
        let journal = try XCTUnwrap(reopened.profile.practiceJournal)
        let result = try XCTUnwrap(NativeFocusedAssessmentSummary.results(kind: .pronunciation, events: journal.events))
        XCTAssertEqual(result.answered, 1)
        XCTAssertNil(result.latestCorrect)
        XCTAssertEqual(journal.events.last?.outcome, .recorded)
        XCTAssertEqual(journal.events.last?.evidence, .pronunciationRecall)
        let saved = reopened.record(for: first, mode: .speak)
        XCTAssertEqual(saved.attempts, 2)
        XCTAssertEqual(saved.completed, 0)
        XCTAssertNil(saved.objectiveAttempts)
        XCTAssertNil(saved.objectiveCorrect)
        let projected = try journal.projectedRecords(lessons: reopened.lessons)
        XCTAssertEqual(projected["speak:" + first.id]?.attempts, 2)
        XCTAssertNil(projected["speak:" + first.id]?.objectiveAttempts)
        XCTAssertNil(projected["speak:" + first.id]?.objectiveCorrect)
        XCTAssertNoThrow(try reopened.makeLocalExport())
        let next = NativeFocusedAssessmentQueue.snapshot(kind: .pronunciation, lessons: [lesson],
            records: reopened.profile.records, events: journal.events)
        XCTAssertNotEqual(next.first?.id, first.id)
        XCTAssertNil(NativeFocusedAssessmentSummary.results(kind: .listening, events: journal.events))
    }

    func testMissedReviewRetainsOnlyOriginalWrongCardsAndNoPassiveReward() throws {
        let lesson = try vocabulary()
        let known = Array(lesson.items.prefix(5))
        let cards = queue(.reading, lesson: lesson, known: known)
        XCTAssertGreaterThanOrEqual(cards.count, 3)
        let missed = Set([cards[0].id, cards[2].id, "not-an-original-source"])
        let retry = NativeFocusedAssessmentRetry.cards(from: cards + [cards[0]], missedIDs: missed, kind: .reading)
        XCTAssertEqual(retry.map(\.id), [cards[0].id, cards[2].id])
        XCTAssertEqual(retry.map(\.options), [cards[0].options, cards[2].options])
        XCTAssertTrue(NativeFocusedAssessmentRetry.cards(from: cards, missedIDs: missed, kind: .listening).isEmpty)
        XCTAssertTrue(NativeFocusedAssessmentRetry.cards(from: cards, missedIDs: missed, kind: .pronunciation).isEmpty)
        XCTAssertTrue(NativeFocusedAssessmentRetry.cards(from: cards, missedIDs: [], kind: .reading).isEmpty)
        let malformed = NativeFocusedAssessmentCard(item: cards[0].item, kind: .reading,
            options: [cards[0].item.english, cards[0].item.english, "other"])
        XCTAssertTrue(NativeFocusedAssessmentRetry.cards(from: [malformed], missedIDs: missed, kind: .reading).isEmpty)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let learner = LocalLearningStore(storageURL: folder.appendingPathComponent("learner.json"))
        for item in known {
            XCTAssertTrue(learner.recordAttempt(item: item, mode: .speak, understood: nil))
        }
        let first = cards[0].item
        XCTAssertTrue(learner.recordAttempt(item: first, mode: .learn, understood: false, evidence: .readingRecall))
        let before = learner.profile.practiceJournal?.events.count
        let xp = learner.expedition.totalXP
        _ = NativeFocusedAssessmentRetry.cards(from: cards, missedIDs: missed, kind: .reading)
        XCTAssertEqual(learner.profile.practiceJournal?.events.count, before)
        XCTAssertEqual(learner.expedition.totalXP, xp)
        XCTAssertTrue(learner.recordAttempt(item: first, mode: .learn, understood: true, evidence: .readingRecall))
        let summary = try XCTUnwrap(NativeFocusedAssessmentSummary.results(kind: .reading,
            events: learner.profile.practiceJournal?.events ?? []))
        XCTAssertEqual(summary.answered, 2)
        XCTAssertEqual(summary.correct, 1)
        XCTAssertEqual(summary.latestCorrect, true)
    }

    func testLatestOutcomeRecoversWithoutErasingHistoricalAccuracy() throws {
        let lesson = try vocabulary()
        let known = Array(lesson.items.prefix(5))
        let target = try XCTUnwrap(known.first)
        let actor = UUID()
        let now = Date()
        // Same encoded second, reversed input order. Actor sequence preserves
        // the actual correct retest after the initial wrong answer.
        let wrong = NativePracticeEvent(id: UUID(), actorID: actor, itemID: target.id,
            mode: .learn, at: now, outcome: .needsPractice, actorSequence: 1, evidence: .readingRecall)
        let recovered = NativePracticeEvent(id: UUID(), actorID: actor, itemID: target.id,
            mode: .learn, at: now, outcome: .understood, actorSequence: 2, evidence: .readingRecall)
        let history = [recovered, wrong]
        let summary = try XCTUnwrap(NativeFocusedAssessmentSummary.results(kind: .reading, events: history))
        XCTAssertEqual(summary.answered, 2)
        XCTAssertEqual(summary.correct, 1)
        XCTAssertEqual(summary.latestCorrect, true)
        let missed = NativeFocusedAssessmentQueue.snapshot(kind: .reading, lessons: [lesson],
            records: introduced(known), events: [wrong])
        XCTAssertEqual(missed.first?.id, target.id)
        let next = NativeFocusedAssessmentQueue.snapshot(kind: .reading, lessons: [lesson],
            records: introduced(known), events: history)
        XCTAssertNotEqual(next.first?.id, target.id)
        XCTAssertNil(NativeFocusedAssessmentSummary.results(kind: .vocabulary, events: history))
    }
    func testUnaidedRecallPreservesDiacriticsAndAbstainsFromAmbiguousPrompts() throws {
        XCTAssertTrue(NativeWrittenRecall.matches("  DZIĘKUJĘ! ", taught: "Dziękuję"))
        XCTAssertTrue(NativeWrittenRecall.matches("dzień   dobry.", taught: "Dzień dobry"))
        XCTAssertFalse(NativeWrittenRecall.matches("dziekuje", taught: "Dziękuję"))
        XCTAssertFalse(NativeWrittenRecall.usable("   ! "))
        let lesson = try vocabulary()
        let item = try XCTUnwrap(lesson.items.first)
        let meaning = NativeWrittenRecall.normalise(item.english)
        let form = NativeWrittenRecall.normalise(item.polish)
        XCTAssertTrue(NativeWrittenRecall.eligible(item, forms: [meaning: [form]]))
        XCTAssertFalse(NativeWrittenRecall.eligible(item, forms: [meaning: [form,"inna forma"]]))
        let cards = queue(.writtenRecall, lesson: lesson, known: [item])
        let card = try XCTUnwrap(cards.first)
        XCTAssertEqual(card.prompt, item.english)
        XCTAssertTrue(card.options.isEmpty)
        XCTAssertFalse(card.acceptsAnswer(" "))
        XCTAssertTrue(card.answerIsCorrect(item.polish.uppercased()))
        XCTAssertFalse(card.answerIsCorrect("inna forma"))
    }

    func testWrittenRecallEvidenceIsIndependentAndSurvivesReopen() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("learner.json")
        let learner = LocalLearningStore(storageURL: url)
        let item = try XCTUnwrap(learner.lessons.first { $0.id == "numbers_1-20" }?.items.first)
        XCTAssertFalse(learner.recordAttempt(item: item, mode: .learn, understood: true, evidence: .writtenRecall))
        XCTAssertTrue(learner.confirmOpenBookIntroduction(item))
        XCTAssertTrue(learner.recordAttempt(item: item, mode: .learn, understood: true, evidence: .vocabularyRecall))
        XCTAssertTrue(learner.recordAttempt(item: item, mode: .learn, understood: false, evidence: .writtenRecall))
        let reopened = LocalLearningStore(storageURL: url)
        let history = try XCTUnwrap(reopened.profile.practiceJournal?.events)
        XCTAssertEqual(NativeFocusedAssessmentSummary.results(kind: .vocabulary, events: history)?.correct, 1)
        XCTAssertEqual(NativeFocusedAssessmentSummary.results(kind: .writtenRecall, events: history)?.correct, 0)
        XCTAssertEqual(NativeFocusedAssessmentSummary.results(kind: .writtenRecall, events: history)?.answered, 1)
        XCTAssertNoThrow(try reopened.makeLocalExport())
    }

    func testSpokenRecallHasEnglishCueOnlyAndRecordedEvidence() throws {
        let lesson = try vocabulary()
        let item = try XCTUnwrap(lesson.items.first)
        let card = try XCTUnwrap(queue(.spokenRecall, lesson: lesson, known: [item]).first)
        XCTAssertEqual(card.prompt, item.english)
        XCTAssertNil(card.correctOption)
        XCTAssertTrue(card.options.isEmpty)
        XCTAssertFalse(card.acceptsAnswer(item.polish))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("learner.json")
        let learner = LocalLearningStore(storageURL: url)
        XCTAssertFalse(learner.recordAttempt(item: item, mode: .speak, understood: nil, evidence: .spokenRecall))
        XCTAssertTrue(learner.confirmOpenBookIntroduction(item))
        XCTAssertFalse(learner.recordAttempt(item: item, mode: .speak, understood: true, evidence: .spokenRecall))
        XCTAssertTrue(learner.recordAttempt(item: item, mode: .speak, understood: nil, evidence: .spokenRecall))
        let reopened = LocalLearningStore(storageURL: url)
        let events = try XCTUnwrap(reopened.profile.practiceJournal?.events)
        XCTAssertEqual(events.last?.outcome, .recorded)
        XCTAssertEqual(events.last?.evidence, .spokenRecall)
        XCTAssertNil(NativeFocusedAssessmentSummary.results(kind: .pronunciation, events: events))
        let summary = try XCTUnwrap(NativeFocusedAssessmentSummary.results(kind: .spokenRecall, events: events))
        XCTAssertEqual(summary.answered, 1)
        XCTAssertNil(summary.latestCorrect)
        XCTAssertEqual(summary.correct, 0)
        XCTAssertNil(reopened.record(for: item, mode: .speak).objectiveCorrect)
        XCTAssertNoThrow(try reopened.makeLocalExport())
    }

}
