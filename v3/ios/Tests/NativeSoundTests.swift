import XCTest
@testable import PathToPolish

@MainActor final class NativeSoundTests: XCTestCase {
    func testCompleteRecordedAlphabetAndCombinationsFromOriginalWords() throws {
        let source = try CatalogLoader.load()
        let studio = try NativeSoundStudio.load(lessons: source)
        XCTAssertEqual(studio.letters.count, 32)
        XCTAssertEqual(studio.combinations.count, 13)
        XCTAssertEqual(studio.letters.first?.label, "A")
        XCTAssertEqual(studio.letters.last?.label, "Ż")
        XCTAssertEqual(studio.combinations.first?.label, "CZ")
        XCTAssertEqual(studio.combinations.last?.label, "DZ")
        XCTAssertEqual(studio.letters[0].polish, "Autobus")
        XCTAssertEqual(studio.letters[0].focus, "A")
        XCTAssertEqual(studio.editorialStatus,
                       "source_only_no_isolated_letter_audio_or_acoustic_certification")
    }

    func testAllSoundExamplesResolveToBundledOriginalMP3sAndSourceIDs() throws {
        let lessons = try CatalogLoader.load()
        let studio = try NativeSoundStudio.load(lessons: lessons)
        let map = Dictionary(uniqueKeysWithValues:
            lessons.flatMap(\.items).map { ($0.id, $0) })
        for record in studio.letters + studio.combinations {
            let original = try XCTUnwrap(map[record.id])
            XCTAssertEqual(record.polish, original.polish)
            XCTAssertEqual(record.english, original.english)
            XCTAssertEqual(record.audio, original.audio)
            XCTAssertNotNil(AudioFiles.referenceURL(for: record.audio))
            XCTAssertEqual(record.polish.components(separatedBy: record.focus).count, 2)
        }
    }

    func testFiveCuratedSoundContrastsContainTwentyFiveValidRecognitionCards() throws {
        let lessons = try CatalogLoader.load()
        let studio = try NativeSoundStudio.load(lessons: lessons)
        XCTAssertEqual(studio.soundLessons.count, 5)
        XCTAssertEqual(studio.soundLessons.flatMap(\.questions).count, 25)
        let map = Dictionary(uniqueKeysWithValues: lessons.map { ($0.id, $0) })
        for deck in studio.soundLessons {
            let lesson = try XCTUnwrap(map[deck.lessonId])
            XCTAssertEqual(lesson.kind, "sounds")
            XCTAssertGreaterThanOrEqual(deck.groups.count, 2)
            XCTAssertGreaterThanOrEqual(Set(deck.questions.compactMap(\.groupId)).count, 2)
            for card in deck.questions {
                let original = try XCTUnwrap(lesson.items.first { $0.id == card.id })
                XCTAssertEqual(card.focus, original.soundFocus)
                XCTAssertEqual(card.groupId, original.soundGroupId)
                XCTAssertEqual(card.audio, original.audio)
                XCTAssertNotNil(AudioFiles.referenceURL(for: card.audio))
                let group = try XCTUnwrap(deck.groups.first { $0.id == card.groupId })
                XCTAssertTrue(group.itemIds.contains(card.id))
            }
        }
    }

    func testSoundGroupLabelsAndHintsCannotDriftFromOriginalSource() throws {
        let lessons = try CatalogLoader.load()
        let studio = try NativeSoundStudio.load(lessons: lessons)
        let deck = try XCTUnwrap(studio.soundLessons.first)
        let owner = try XCTUnwrap(lessons.first { $0.id == deck.lessonId })
        let source = try XCTUnwrap(owner.soundGroups)
        XCTAssertTrue(NativeSoundStudio.groupsMatch(deck.groups, original: source))
        let first = try XCTUnwrap(source.first)
        let changed = SoundGroup(id: first.id, label: "Different answer",
            ipa: first.ipa, hint: first.hint, itemIds: first.itemIds)
        XCTAssertFalse(NativeSoundStudio.groupsMatch([changed]+Array(source.dropFirst()),original:source))
        XCTAssertFalse(NativeSoundStudio.groupsMatch(Array(source.reversed()),original:source))
        XCTAssertFalse(NativeSoundStudio.groupsMatch([first]+Array(source.dropLast()),original:source))
    }

    func testSoundSpeakingUsesOnlyOriginalGroupWordsWithEligibleAudio() throws {
        let lessons = try CatalogLoader.load()
        let studio = try NativeSoundStudio.load(lessons: lessons)
        for deck in studio.soundLessons {
            for card in deck.questions {
                let group = try XCTUnwrap(card.groupId)
                let original = try XCTUnwrap(NativeSoundWordPractice.original(
                    itemID: card.id, lessonID: deck.lessonId, groupID: group, lessons: lessons))
                XCTAssertEqual(original.polish,card.polish)
                XCTAssertEqual(original.english,card.english)
                XCTAssertEqual(original.audio,card.audio)
                XCTAssertEqual(original.soundFocus,card.focus)
                XCTAssertNil(NativeSoundWordPractice.original(itemID: card.id,
                    lessonID: deck.lessonId,groupID: "other",lessons: lessons))
                XCTAssertNil(NativeSoundWordPractice.original(itemID: card.id,
                    lessonID: "other",groupID: group,lessons: lessons))
            }
        }
    }

    func testEarRoundRequiresPlaybackAndRejectsStaleCallbacksAndDuplicateAnswers() throws {
        let studio = try NativeSoundStudio.load(lessons: CatalogLoader.load())
        let lesson = try XCTUnwrap(studio.soundLessons.first)
        let cards = lesson.questions
        let allowed = Set(lesson.groups.map(\.id))
        let first = try XCTUnwrap(cards.first)
        let expected = try XCTUnwrap(first.groupId)
        let wrong = try XCTUnwrap(allowed.first { $0 != expected })
        var round = NativeSoundEarRound(questions: cards)
        let original = round.generation
        XCTAssertFalse(round.answer(expected, allowedGroups: allowed))
        round.playbackStarted(success: false, generation: original)
        XCTAssertFalse(round.heard)
        round.advance()
        XCTAssertEqual(round.position, 0)
        round.playbackStarted(success: true, generation: original)
        XCTAssertFalse(round.answer("unknown", allowedGroups: allowed))
        XCTAssertTrue(round.answer(wrong, allowedGroups: allowed))
        XCTAssertFalse(round.answer(expected, allowedGroups: allowed))
        XCTAssertEqual(round.answered, 1)
        XCTAssertEqual(round.correct, 0)
        XCTAssertEqual(round.missed.map(\.id), [first.id])
        round.advance()
        XCTAssertEqual(round.position, 1)
        round.playbackStarted(success: true, generation: original)
        XCTAssertFalse(round.heard)
        XCTAssertNil(round.choice)
        while let card = round.current {
            round.playbackStarted(success: true, generation: round.generation)
            XCTAssertTrue(round.answer(try XCTUnwrap(card.groupId), allowedGroups: allowed))
            round.advance()
        }
        XCTAssertTrue(round.finished)
        XCTAssertEqual(round.answered,cards.count)
        XCTAssertEqual(round.correct,cards.count-1)
        var retry = NativeSoundEarRound(questions: round.missed)
        retry.playbackStarted(success: true, generation: retry.generation)
        XCTAssertTrue(retry.answer(expected, allowedGroups: allowed))
        retry.advance()
        XCTAssertTrue(retry.finished)
        XCTAssertEqual(retry.correct,1)
        XCTAssertTrue(retry.missed.isEmpty)
    }

    func testBrowsingAndSoundEarQuizCannotAwardXPOrAdvanceCourse() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        let location = directory.appendingPathComponent("learner.json")
        defer { try? FileManager.default.removeItem(at: directory) }
        let learner = LocalLearningStore(storageURL: location)
        XCTAssertNil(learner.catalogError)
        XCTAssertNotNil(learner.soundStudio)
        let firstCourse = try XCTUnwrap(learner.nextLesson?.id)
        let studio = try XCTUnwrap(learner.soundStudio)
        XCTAssertEqual(studio.soundLessons.count, 5)
        XCTAssertEqual(learner.expedition.totalXP, 0)
        XCTAssertTrue(learner.profile.records.isEmpty)
        XCTAssertEqual(learner.nextLesson?.id, firstCourse)
        let reopened = LocalLearningStore(storageURL: location)
        XCTAssertEqual(reopened.expedition.totalXP, 0)
        XCTAssertTrue(reopened.profile.records.isEmpty)
    }
}
