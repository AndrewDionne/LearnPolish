import Foundation
import Combine

enum NativeHomeLearningRoute {
    case guided(GuidedFoundationStep)
    case core(Lesson)
}

struct PracticeRecord: Codable {
    var attempts: Int = 0
    var completed: Int = 0
    // Optional for old on-device profiles. nil = no verified objective quiz
    // evidence; legacy "Got it" remains a self-assessment, not quiz accuracy.
    var objectiveAttempts: Int?
    var objectiveCorrect: Int?
    var reviewLevel: Int = 0
    var lastAttempt: Date?
    var nextReview: Date?
}

/// A lesson-specific resume cursor. An attempt, not navigation, is the only
/// evidence of learning; this cursor is not itself a score or completion.
struct LocalPracticeCursor: Codable {
    let itemID: String
    let mode: PracticeMode
    let lastOpened: Date
}

struct LocalGuidedCursor: Codable {
    let itemID: String
    let lastOpened: Date
    // Optional so existing saved positions and exported JSON remain decodable.
    let phase: GuidedExercisePhase?
}

struct LocalLearner: Codable {
    // A device-local record identifier, never a login or API credential.
    var localID = UUID()
    // The anonymous learner follows a deliberately restored profile. This
    // separate actor stays specific to the receiving device and must never
    // be copied from another phone's archive.
    var deviceActorID: UUID?
    // Set only after an explicit validated two-device merge. From then on,
    // daily XP uses a canonical UTC day rather than each phone's timezone.
    var linkedUTCEpoch: UUID?
    var firstOpened = Date()
    // Independent guided pathway cursor: never rewrites source lesson IDs.
    var guidedStepID: String?
    var guidedItemID: String?
    var lastCoreLessonID: String?
    var lastLessonID: String?
    var lastItemID: String?
    var lastMode: PracticeMode?
    // Optional for older device-local JSON and exported history:
    // multiple sets can now be paused without overwriting one another.
    var practiceCursors: [String: LocalPracticeCursor]?
    var guidedCursors: [String: LocalGuidedCursor]?
    var records: [String: PracticeRecord] = [:]
    // Deliberate open-book confirmation, not a scored attempt or XP. Older
    // local files omit this optional first-exposure metadata.
    var openBookIntroductions: [String: Date]?
    // Last *presented* adaptive batch, even when skipped. No grade or XP.
    var adaptiveLastInsertionAt: Date?
    // Ungraded study receipts for specific missed journal answers, not mastery.
    var adaptiveRemedialStudies: [String: Date]?
    // Optional for backward-compatible loading of V3 profiles created before XP.
    var expedition: LocalExpedition?
    // Optional so earlier V3 local profiles continue decoding unchanged.
    var tourist: LocalTouristProgress?
    // Optional keeps prior local V3 files byte-compatible. A journal opened
    // after existing attempts explicitly flags historical aggregates as legacy.
    var practiceJournal: NativePracticeJournal?
}

struct LocalRestorePreview: Identifiable {
    let id = UUID()
    let archive: LocalProgressArchive
    let expectedLocalProfile: Data
    let source: String
    var importedAttempts: Int {
        archive.profile.records.values.reduce(0) { $0 + $1.attempts }
    }
    var importedXP: Int { archive.profile.expedition?.totalXP ?? 0 }
}

struct LocalProgressBackup: Identifiable {
    let url: URL
    let savedAt: Date
    var id: URL { url }
}

@MainActor final class LocalLearningStore: ObservableObject {
    @Published private(set) var profile: LocalLearner
    @Published private(set) var lessons: [Lesson] = []
    @Published private(set) var guidedFoundations: [GuidedFoundationStep] = []
    @Published private(set) var soundStudio: NativeSoundStudio?
    @Published private(set) var sourceExposure: NativeSourceExposure?
    @Published private(set) var touristCatalog: TouristCatalog?
    @Published private(set) var coreJourney: CoreJourney?
    @Published private(set) var unifiedJourney: NativeUnifiedJourney?
    // Optional geography is loaded once with the catalog. It must not
    // prevent learning when the experimental map is absent.
    private(set) var learningExpeditionMap: NativeExpeditionMap?
    @Published private(set) var regions: [PolandRegion] = []
    @Published private(set) var catalogError: String?
    @Published private(set) var saveError: String?

    private let storageURL: URL
    private let canSave: Bool

    init(storageURL overrideURL: URL? = nil, bundle: Bundle = .main) {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory,
                                                 in: .userDomainMask)[0]
        storageURL = overrideURL ?? directory.appendingPathComponent("PathToPolish/local-learner.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if FileManager.default.fileExists(atPath: storageURL.path) {
            do {
                profile = try decoder.decode(LocalLearner.self, from: Data(contentsOf: storageURL))
                canSave = true
            } catch {
                profile = LocalLearner()
                canSave = false
                saveError = "Saved progress could not be loaded. It has been left untouched; no new data will overwrite it."
            }
        } else {
            profile = LocalLearner()
            canSave = true
        }
        do {
            let source = try CatalogLoader.load(bundle: bundle)
            let journey = try CoreJourney(lessons: source, bundle: bundle)
            let sourceRegions = try PolandRegionCatalog.load(bundle: bundle)
            let guided = try GuidedFoundationPath.load(lessons: source, bundle: bundle)
            let unified = try NativeUnifiedJourney(guided: guided, core: journey)
            let sourceSounds = try NativeSoundStudio.load(lessons: source, bundle: bundle)
            let sourceIntroductions = try NativeSourceExposure.load(lessons: source, bundle: bundle)
            let tourists = try TouristCatalog.load(lessons: source, bundle: bundle)
            // Source-drifted or malformed journals must not be saved over,
            // including unknown newer event region IDs. Old nil-region
            // snapshots are compatible but not cloud-map eligible.
            try profile.practiceJournal?.validateSource(
                lessons: source, regions: sourceRegions)
            guard NativeOpenBookIntroductions.valid(profile.openBookIntroductions, lessons: source),
                  profile.adaptiveLastInsertionAt?.timeIntervalSince1970.isFinite ?? true,
                  NativeAdaptiveRemediation.valid(profile.adaptiveRemedialStudies,
                    events: profile.practiceJournal?.events ?? []) else {
                throw CatalogLoadError.invalid("Invalid open-book source history")
            }
            lessons = source
            coreJourney = journey
            unifiedJourney = unified
            learningExpeditionMap = NativeExpeditionMap.load(journey:unified)
            regions = sourceRegions
            guidedFoundations = guided
            soundStudio = sourceSounds
            sourceExposure = sourceIntroductions
            touristCatalog = tourists
        } catch {
            catalogError = error.localizedDescription
        }
    }

    // Tourist scenarios are metadata through the existing source cards, not
    // a new XP ledger. Unit progress is stored separately from Core Continue.
    var touristProgress: LocalTouristProgress { profile.tourist ?? LocalTouristProgress() }
    var touristUnits: [TouristUnit] { touristCatalog?.units ?? [] }

    var nextTouristUnit: TouristUnit? {
        // Browsing completed lessons must not replace the next unfinished
        // scenario shown on Home.
        if let id = touristProgress.unitID,
           let unit = touristUnits.first(where: { $0.id == id }),
           unit.steps.indices.contains(where: {
               !touristProgress.isComplete(unitID: id, stepIndex: $0)
           }) { return unit }
        return touristUnits.first { unit in
            unit.steps.indices.contains(where: {
                !touristProgress.isComplete(unitID: unit.id, stepIndex: $0)
            })
        }
    }

    func touristStepAttemptCount(unit: TouristUnit, index: Int) -> Int {
        touristProgress.attemptedCount(unitID: unit.id, stepIndex: index)
    }

    func touristStepComplete(unit: TouristUnit, index: Int) -> Bool {
        touristProgress.isComplete(unitID: unit.id, stepIndex: index)
    }

    func originalTouristItem(_ id: String, unit: TouristUnit, stepIndex: Int) -> LessonItem? {
        guard unit.steps.indices.contains(stepIndex),
              let reference = unit.steps[stepIndex].items.first(where: { $0.id == id }),
              let original = lessons.first(where: { $0.id == unit.steps[stepIndex].lessonId })?
                .items.first(where: { $0.id == id }),
              original.polish == reference.polish, original.english == reference.english,
              original.audio == reference.audio, original.referenceReview != "practice_only" else {
            return nil
        }
        return original
    }

    func rememberTouristPosition(unit: TouristUnit, stepIndex: Int, itemID: String) {
        guard touristUnits.contains(where: { $0.id == unit.id }),
              unit.steps.indices.contains(stepIndex),
              unit.steps[stepIndex].items.contains(where: { $0.id == itemID }) else { return }
        var progress = touristProgress
        guard progress.unitID != unit.id || progress.stepIndex != stepIndex ||
              progress.itemID != itemID else { return }
        progress.unitID = unit.id
        progress.stepIndex = stepIndex
        progress.itemID = itemID
        _ = persistTouristProgress(progress)
    }

    // Cursor/completion changes have their own atomic write. On failure,
    // the last committed profile stays authoritative, including its cursor.
    private func persistTouristProgress(_ progress: LocalTouristProgress) -> Bool {
        guard canSave else { return false }
        var candidate = profile
        candidate.tourist = progress
        do {
            try persist(candidate)
            profile = candidate
            saveError = nil
            return true
        } catch {
            saveError = "Scenario progress could not be saved. Please try again."
            return false
        }
    }

    // Only actual self-rated / answered / successfully recorded attempts count.
    // Navigation, playback, previews and skipping do not earn duplicate XP.
    @discardableResult
    func recordTouristAttempt(unit: TouristUnit, stepIndex: Int,
                              itemID: String, understood: Bool?) -> Bool {
        guard let confirmed = touristUnits.first(where: { $0.id == unit.id }),
              confirmed.steps.indices.contains(stepIndex),
              let item = originalTouristItem(itemID, unit: confirmed, stepIndex: stepIndex) else {
            return false
        }
        let mode = confirmed.steps[stepIndex].mode
        var progress = touristProgress
        let key = LocalTouristProgress.key(unitID: unit.id, stepIndex: stepIndex)
        progress.attemptedByStep[key, default: []].insert(itemID)
        progress.unitID = unit.id
        progress.stepIndex = stepIndex
        progress.itemID = itemID
        // Persist scenario cursor, original attempt, journal and XP together.
        return recordAttempt(item: item, mode: mode, understood: understood,
                             evidence: nil, tourist: progress)
    }

    // A skipped or partly answered step is NOT silently certified complete.
    @discardableResult
    func finishTouristStep(unit: TouristUnit, stepIndex: Int) -> Bool {
        guard let confirmed = touristUnits.first(where: { $0.id == unit.id }),
              confirmed.steps.indices.contains(stepIndex) else { return false }
        var progress = touristProgress
        let step = confirmed.steps[stepIndex]
        let key = LocalTouristProgress.key(unitID: unit.id, stepIndex: stepIndex)
        let attempted = progress.attemptedByStep[key] ?? []
        let complete = step.items.allSatisfy { attempted.contains($0.id) }
        if complete {
            progress.completedSteps.insert(key)
            if confirmed.steps.indices.contains(stepIndex + 1) {
                progress.unitID = unit.id
                progress.stepIndex = stepIndex + 1
                progress.itemID = nil
            } else if let next = touristUnits.first(where: { $0.order == unit.order + 1 }) {
                progress.unitID = next.id
                progress.stepIndex = 0
                progress.itemID = nil
            } else {
                progress.unitID = nil
                progress.stepIndex = 0
                progress.itemID = nil
            }
        } else {
            progress.unitID = unit.id
            progress.stepIndex = stepIndex
            progress.itemID = step.items.first(where: { !attempted.contains($0.id) })?.id
        }
        return persistTouristProgress(progress) && complete
    }

    var course: [Lesson] { coreJourney?.ordered ?? [] }
    var explore: [Lesson] { coreJourney?.explore ?? [] }

    var nextGuidedStep: GuidedFoundationStep? {
        if let id = profile.guidedStepID,
           let step = guidedFoundations.first(where: { $0.id == id }) {
            return step
        }
        return guidedFoundations.first(where: { step in
            !GuidedExercisePlan.isComplete(step: step, records: profile.records)
        })
    }

    /// A single source-validated Journey 1 recommendation, not two competing
    /// "Continue" pathways. Browsing a later step never bypasses unfinished
    /// source items or fabricates mastery. Open steps are not hard-locked.
    var adaptiveJourneyNextNode: NativeUnifiedJourneyNode? {
        guard let journey = unifiedJourney, let core = coreJourney else { return nil }
        return NativeAdaptiveJourneyPlan.nextNode(journey: journey, guided: guidedFoundations,
            core: core, records: profile.records, explicitIntroductions: openBookIntroducedIDs)
    }

    var adaptiveJourneyCoveredCount: Int {
        guard let journey = unifiedJourney else { return 0 }
        return adaptiveJourneyNextNode.flatMap { next in journey.nodes.firstIndex { $0.id == next.id } }
            ?? journey.nodes.count
    }

    var expeditionStops: [NativeExpeditionMap.Stop] {
        guard let map = learningExpeditionMap, let journey = unifiedJourney else { return [] }
        return map.stops(journey:journey,coveredPrefix:adaptiveJourneyCoveredCount)
    }

    func adaptiveInsertionCards(inline: Bool, now: Date = Date()) -> [NativeFocusedAssessmentCard] {
        guard let journey = unifiedJourney, let core = coreJourney else { return [] }
        let ids = NativeAdaptiveJourneyPlan.allowedIDs(journey: journey,
            guided: guidedFoundations, core: core, records: profile.records,
            explicitIntroductions: openBookIntroducedIDs)
        let events = profile.practiceJournal?.events ?? []
        let exposures = profile.openBookIntroductions ?? [:]
        guard NativeAdaptiveJourneyPlan.shouldOffer(events: events, exposureTimes: exposures,
            allowedIDs: ids, lastPresented: profile.adaptiveLastInsertionAt, now: now, inline: inline)
        else { return [] }
        return NativeAdaptiveJourneyPlan.snapshot(lessons: lessons, records: profile.records,
            events: events, allowedIDs: ids, now: now, explicitIntroductions: openBookIntroducedIDs,
            exposureTimes: exposures, remedialStudies: profile.adaptiveRemedialStudies ?? [:])
    }

    /// Confirm only a current, genuine missed skill. Study never writes an
    /// answer, XP, first exposure, or progress record.
    @discardableResult
    func confirmAdaptiveRemedialStudy(_ card: NativeFocusedAssessmentCard, now: Date = Date()) -> Bool {
        guard canSave, let missID = card.remedialMissID else { return false }
        let events = profile.practiceJournal?.events ?? []
        let latest = NativeAdaptiveRemediation.latestMisses(events: events)
        guard let miss = latest[missID.uuidString], miss.itemID == card.id,
              miss.evidence == card.kind.evidence, miss.mode == card.kind.mode,
              now >= miss.at, now.timeIntervalSince1970.isFinite else { return false }
        var next = profile
        var receipts = (next.adaptiveRemedialStudies ?? [:]).filter { latest[$0.key] != nil }
        if receipts[missID.uuidString] != nil { return true }
        receipts[missID.uuidString] = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970))
        next.adaptiveRemedialStudies = receipts
        guard NativeAdaptiveRemediation.valid(receipts, events: events) else { return false }
        do {
            try persist(next)
            profile = next
            saveError = nil
            return true
        } catch {
            saveError = "Practice position could not be saved."
            return false
        }
    }

    /// Persist only the presentation throttle so a skipped batch cannot
    /// repeatedly interrupt the next word. No learning event or XP.
    @discardableResult
    func markAdaptiveInsertionPresented(at now: Date = Date()) -> Bool {
        guard canSave else { return false }
        var next = profile
        next.adaptiveLastInsertionAt = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970))
        do {
            try persist(next)
            profile = next
            saveError = nil
            return true
        } catch {
            saveError = "Practice position could not be saved."
            return false
        }
    }

    var homeLearningRoute: NativeHomeLearningRoute? {
        guard let next = adaptiveJourneyNextNode else { return nil }
        switch next.route {
        case .guided(let id):
            return guidedFoundations.first(where: { $0.id == id }).map {
                .guided($0)
            }
        case .lesson(let id):
            return course.first(where: { $0.id == id }).map { .core($0) }
        case .soundLab, .scenarios, .adaptiveJourney, .adaptiveActivity:
            return nil
        }
    }

    var unifiedJourneyStepsCompleted: Int {
        guard let journey = unifiedJourney, let core = coreJourney else { return 0 }
        return journey.completedSteps(guided: guidedFoundations, core: core,
                                      records: profile.records)
    }

    var unifiedJourneyStepsTotal: Int {
        unifiedJourney?.nodes.count ?? 0
    }

    func guidedPractisedCount(_ step: GuidedFoundationStep) -> Int {
        step.items.filter { GuidedExercisePlan.introduced($0, records: profile.records) }.count
    }

    var openBookIntroducedIDs: Set<String> {
        Set(profile.openBookIntroductions?.keys.map { $0 } ?? [])
    }

    /// The learner explicitly confirms study of the displayed original
    /// vocabulary. This saves exposure only; no journal attempt, grade or XP.
    @discardableResult
    func confirmOpenBookIntroduction(_ item: LessonItem) -> Bool {
        guard canSave, let owner = lessons.first(where: { lesson in
            lesson.kind == "vocabulary" && lesson.items.contains(where: { $0.id == item.id })
        }), let original = owner.items.first(where: { $0.id == item.id }),
              original.polish == item.polish, original.english == item.english,
              original.audio == item.audio, original.referenceReview == item.referenceReview
        else { return false }
        if NativeOpenBookIntroductions.contains(item.id, records: profile.records,
                                                  explicitIDs: openBookIntroducedIDs) { return true }
        var next = profile
        var confirmations = next.openBookIntroductions ?? [:]
        confirmations[item.id] = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        next.openBookIntroductions = confirmations
        do {
            try persist(next)
            profile = next
            saveError = nil
            return true
        } catch {
            saveError = "Learning position could not be saved. Please try again."
            return false
        }
    }

    func sourceItem(for reference: GuidedRecordedItem) -> LessonItem? {
        lessons.lazy.flatMap(\.items).first { $0.id == reference.id }
    }

    /// The cursor belongs to the main sequential journey, not temporary
    /// excursions to earlier prerequisites or future lessons in the Library.
    /// Unlike an attempt, navigating never awards XP or proves comprehension.
    func rememberGuidedPosition(stepID: String, itemID: String,
                                phase: GuidedExercisePhase = .introduce) {
        guard let step = guidedFoundations.first(where: { $0.id == stepID }),
              step.items.contains(where: { $0.id == itemID }), canSave else { return }
        var next = profile
        // Every independently opened foundation set has its own resume point,
        // while the sequential Continue cursor is left untouched by excursions.
        var cursors = next.guidedCursors ?? [:]
        cursors[stepID] = LocalGuidedCursor(itemID: itemID, lastOpened: Date(),
                                           phase: phase)
        next.guidedCursors = cursors
        if next.guidedStepID == nil || next.guidedStepID == stepID {
            next.guidedStepID = stepID
            next.guidedItemID = itemID
        }
        do {
            try persist(next)
            profile = next
            saveError = nil
        } catch {
            saveError = "Guided lesson position could not be saved. Check available storage."
        }
    }

    var activeGuidedSteps: [GuidedFoundationStep] {
        let cursors = profile.guidedCursors ?? [:]
        return guidedFoundations.filter {
            cursors[$0.id] != nil || $0.id == profile.guidedStepID
        }.sorted {
            (cursors[$0.id]?.lastOpened ?? .distantPast) >
            (cursors[$1.id]?.lastOpened ?? .distantPast)
        }
    }

    func guidedResumeItemID(for stepID: String) -> String? {
        profile.guidedCursors?[stepID]?.itemID ??
            (profile.guidedStepID == stepID ? profile.guidedItemID : nil)
    }

    func guidedResumePhase(for stepID: String) -> GuidedExercisePhase {
        profile.guidedCursors?[stepID]?.phase ?? .introduce
    }

    /// Reaching the end advances the *navigation cursor* only. It does not
    /// mark a skipped item practised or grant XP. Side excursions cannot
    /// overwrite an active step's cursor.
    @discardableResult
    func finishedGuidedStep(_ stepID: String) -> Bool {
        guard let index = guidedFoundations.firstIndex(where: { $0.id == stepID })
        else { return false }
        if let active = profile.guidedStepID, active != stepID {
            return true
        }
        guard canSave else { return false }
        var next = profile
        next.guidedStepID = guidedFoundations.indices.contains(index + 1)
            ? guidedFoundations[index + 1].id : nil
        next.guidedItemID = nil
        do {
            try persist(next)
            profile = next
            saveError = nil
            return true
        } catch {
            saveError = "Guided lesson position could not be saved. Check available storage."
            return false
        }
    }

    func firstUnpractisedGuidedIndex(_ step: GuidedFoundationStep) -> Int? {
        step.items.firstIndex {
            !GuidedExercisePlan.introduced($0, records: profile.records)
        }
    }
    var nextLesson: Lesson? {
        if let id = profile.lastCoreLessonID,
           let lesson = course.first(where: { $0.id == id }) { return lesson }
        if let id = profile.lastLessonID,
           let lesson = course.first(where: { $0.id == id }) { return lesson }
        return course.first
    }

    var completedItems: Int {
        Set(profile.records.filter { $0.value.completed > 0 }
            .compactMap { key, _ in key.split(separator: ":", maxSplits: 1).last.map(String.init) }).count
    }

    var attempts: Int { profile.records.values.reduce(0) { $0 + $1.attempts } }

    var expedition: LocalExpedition { profile.expedition ?? LocalExpedition() }

    func chooseRegion(_ id: String) {
        guard regions.contains(where: { $0.id == id }) else { return }
        var map = expedition
        map.choose(id, validRegions: Set(regions.map(\.id)))
        profile.expedition = map
        save()
    }

    var dueReviews: [(Lesson, LessonItem)] {
        let now = Date()
        return lessons.filter { $0.kind != "reading" }.flatMap { lesson in
            lesson.items.compactMap { item -> (Lesson, LessonItem)? in
                guard let record = profile.records["learn:" + item.id],
                      let due = record.nextReview, due <= now else { return nil }
                return (lesson, item)
            }
        }
    }

    func record(for item: LessonItem, mode: PracticeMode) -> PracticeRecord {
        profile.records[mode.rawValue + ":" + item.id] ?? PracticeRecord()
    }

    func rememberPosition(lesson: Lesson, item: LessonItem, mode: PracticeMode) {
        guard lesson.items.contains(where: { $0.id == item.id }),
              lesson.availableModes.contains(mode), canSave else { return }
        var next = profile
        next.lastLessonID = lesson.id
        if coreJourney?.placements[lesson.id] != nil {
            next.lastCoreLessonID = lesson.id
        }
        next.lastItemID = item.id
        next.lastMode = mode
        var cursors = next.practiceCursors ?? [:]
        cursors[lesson.id] = LocalPracticeCursor(itemID: item.id,
                                                 mode: mode, lastOpened: Date())
        next.practiceCursors = cursors
        do {
            try persist(next)
            profile = next
            saveError = nil
        } catch {
            saveError = "Lesson position could not be saved. Check device storage."
        }
    }

    func practiceCursor(for lessonID: String) -> LocalPracticeCursor? {
        if let cursor = profile.practiceCursors?[lessonID] {
            return cursor
        }
        // Pre-upgrade local profiles have only the single legacy cursor.
        if profile.lastLessonID == lessonID,
           let id = profile.lastItemID, let mode = profile.lastMode {
            return LocalPracticeCursor(itemID: id, mode: mode,
                                       lastOpened: profile.firstOpened)
        }
        return nil
    }

    var activePracticeLessons: [Lesson] {
        lessons.filter { practiceCursor(for: $0.id) != nil }
            .sorted {
                (practiceCursor(for: $0.id)?.lastOpened ?? .distantPast) >
                (practiceCursor(for: $1.id)?.lastOpened ?? .distantPast)
            }
    }

    /// nil = ungraded Speak attempt; never claims pronunciation success.
    /// Each actual card attempt has one immutable UUID in the local journal.
    /// The existing aggregate review and daily XP logic remains authoritative
    /// for this device until safe cross-device reconciliation is certified.
    @discardableResult
    func recordAttempt(item: LessonItem, mode: PracticeMode, understood: Bool?,
                       evidence: NativePracticeEvent.Evidence? = nil) -> Bool {
        recordAttempt(item: item, mode: mode, understood: understood,
                      evidence: evidence, tourist: nil)
    }

    private func recordAttempt(item: LessonItem, mode: PracticeMode, understood: Bool?,
                               evidence: NativePracticeEvent.Evidence?,
                               tourist: LocalTouristProgress?) -> Bool {
        guard canSave, (mode == .speak) == (understood == nil), let owner = lessons.first(where: { lesson in
            lesson.items.contains(where: { $0.id == item.id })
        }), let original = owner.items.first(where: { $0.id == item.id }),
        original.polish == item.polish, original.english == item.english,
        original.audio == item.audio, original.referenceReview == item.referenceReview,
        owner.availableModes.contains(mode),
        evidence == nil || (evidence?.isObjectiveAnswer == (understood != nil) &&
            evidence?.isValid(mode: mode, lesson: owner, item: original) == true),
        evidence?.isFocusedRecall != true || NativeOpenBookIntroductions.contains(original.id,
            records: profile.records, explicitIDs: openBookIntroducedIDs),
        mode != .listen || (original.audio != nil && original.referenceReview != "practice_only"),
        regions.contains(where: { $0.id == expedition.selectedRegion }) else {
            return false
        }
        // The existing JSON codec preserves whole-second ISO8601 dates.
        // Canonicalize new source events before persistence so two exported
        // copies have bit-identical timestamps and UUID payloads.
        let actualTime = Date()
        let now = Date(timeIntervalSince1970: floor(actualTime.timeIntervalSince1970))
        var next = profile
        var journal = next.practiceJournal ?? NativePracticeJournal(
            startedAt: now,
            // Older XP-only data is also history, even if record counters are
            // absent. It cannot be silently attributed to new journal events.
            hasLegacyHistory: !next.records.isEmpty ||
                !(next.expedition?.events.isEmpty ?? true))
        let outcome: NativePracticeEvent.Outcome = mode == .speak ? .recorded :
            (understood == true ? .understood : .needsPractice)
        let actorID = next.deviceActorID ?? next.localID
        let actorCount = journal.events.filter { $0.actorID == actorID }.count
        let lastPosition = journal.events.compactMap {
            $0.actorID == actorID ? $0.actorSequence : nil
        }.max() ?? 0
        let entry = NativePracticeEvent(id: UUID(), actorID: actorID,
            itemID: item.id, mode: mode, at: now, outcome: outcome,
            regionID: (next.expedition ?? LocalExpedition()).selectedRegion,
            actorSequence: max(actorCount, lastPosition) + 1,
            evidence: evidence)
        do {
            try journal.append(entry)
        } catch {
            saveError = "Practice journal is full or unavailable. No new attempt was recorded."
            return false
        }

        let key = mode.rawValue + ":" + item.id
        var record = next.records[key] ?? PracticeRecord()
        record.attempts += 1
        record.lastAttempt = now
        if understood == true { record.completed += 1 }
        if evidence?.isObjectiveAnswer == true {
            record.objectiveAttempts = (record.objectiveAttempts ?? 0) + 1
            // A real incorrect answer is a measured zero, NOT missing
            // evidence; nil is reserved for pre-objective legacy records.
            record.objectiveCorrect = (record.objectiveCorrect ?? 0) +
                (understood == true ? 1 : 0)
        }
        if mode == .learn, let understood {
            if understood {
                record.reviewLevel = min(record.reviewLevel + 1, 7)
                let days = [1, 3, 7, 14, 30, 60, 90][record.reviewLevel - 1]
                // V2 review.ts uses elapsed 24-hour days, not calendar-day DST shifts.
                record.nextReview = now.addingTimeInterval(TimeInterval(days) * 86_400)
            } else {
                record.reviewLevel = 0
                record.nextReview = now
            }
        }
        next.records[key] = record
        next.practiceJournal = journal
        if let tourist { next.tourist = tourist }
        // The same atomic profile snapshot includes XP, review and the event.
        // Local daily dedup remains unchanged; family XP remains independent.
        var map = next.expedition ?? LocalExpedition()
        _ = map.award(itemID: item.id, mode: mode,
                      tier: owner.difficultyTier.flatMap { (1...5).contains($0) ? $0 : nil } ?? 1,
                      // Preserve full event time for strict post-login
                      // family eligibility within the current live session.
                      // The journal remains whole-second for JSON portability.
                      at: actualTime,
                      useUTCDay: next.linkedUTCEpoch == journal.epochID)
        next.expedition = map
        do {
            try persist(next)
            profile = next
            saveError = nil
            return true
        } catch {
            saveError = "Progress could not be saved. No new attempt or XP was recorded."
            return false
        }
    }

    private var localBackupDirectory: URL {
        storageURL.deletingLastPathComponent()
            .appendingPathComponent("RestoreBackups", isDirectory: true)
    }

    private func encodedProfile(_ candidate: LocalLearner) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(candidate)
    }

    /// UI-controlled file access. A maliciously large document is rejected
    /// *before* decoding or opening a confirmation dialog.
    private func readBoundedData(from file: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var data = Data()
        while data.count <= 16_000_000 {
            let available = min(65_536, 16_000_001 - data.count)
            let chunk = try handle.read(upToCount: available) ?? Data()
            if chunk.isEmpty { break }
            data.append(chunk)
        }
        guard data.count <= 16_000_000 else {
            throw LocalProgressArchiveError.invalid
        }
        return data
    }

    private func verifyRestoreArchive(_ archive: LocalProgressArchive) throws {
        guard canSave, catalogError == nil, saveError == nil else {
            throw LocalProgressArchiveError.unavailable
        }
        try LocalRestoreValidation.validate(archive,
            lessons: lessons, regions: regions,
            guided: guidedFoundations, touristUnits: touristUnits,
            core: coreJourney)
    }

    private func preview(_ archive: LocalProgressArchive,
                         source: String) throws -> LocalRestorePreview {
        try verifyRestoreArchive(archive)
        return LocalRestorePreview(archive: archive,
                                   expectedLocalProfile: try encodedProfile(profile),
                                   source: source)
    }

    func previewImportedProgress(from file: URL) throws -> LocalRestorePreview {
        let accessed = file.startAccessingSecurityScopedResource()
        defer { if accessed { file.stopAccessingSecurityScopedResource() } }
        let archive = try LocalProgressArchive.decode(readBoundedData(from: file))
        return try preview(archive, source: "Selected progress file")
    }

    /// RestoreBackups are private internal JSON archives, not CloudKit
    /// records. No automatic restore or deletion ever occurs.
    var localRestoreBackups: [LocalProgressBackup] {
        let manager = FileManager.default
        guard let urls = try? manager.contentsOfDirectory(
            at: localBackupDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey,
                                         .creationDateKey],
            options: [.skipsHiddenFiles]) else { return [] }
        return urls.compactMap { file -> LocalProgressBackup? in
            guard file.lastPathComponent.hasPrefix("local-backup-"),
                  file.pathExtension == "json",
                  let values = try? file.resourceValues(forKeys:
                      [.isRegularFileKey, .isSymbolicLinkKey, .creationDateKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
            return LocalProgressBackup(url: file, savedAt: values.creationDate ?? .distantPast)
        }
        .sorted { $0.savedAt > $1.savedAt }
        .prefix(20)
        .map { $0 }
    }

    /// Explicitly deletes app-owned restore backups ONLY. The current local
    /// learner and user-exported files outside the app remain untouched.
    /// The delete action is separate from resetting active learning progress.
    @discardableResult
    func deleteLocalRestoreBackups() throws -> Int {
        let dir = localBackupDirectory
        let manager = FileManager.default
        guard manager.fileExists(atPath: dir.path) else { return 0 }
        let candidates = try manager.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles])
        var deleted = 0
        for file in candidates {
            guard file.deletingLastPathComponent().standardizedFileURL ==
                      dir.standardizedFileURL,
                  file.lastPathComponent.hasPrefix("local-backup-"),
                  file.pathExtension == "json",
                  let values = try? file.resourceValues(forKeys:
                      [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            try manager.removeItem(at: file)
            deleted += 1
        }
        return deleted
    }

    func previewLocalBackup(_ backup: LocalProgressBackup) throws -> LocalRestorePreview {
        // File-system scope is restricted to the private app-owned directory;
        // a symbolic link to an arbitrary user document is never accepted.
        guard backup.url.deletingLastPathComponent().standardizedFileURL ==
                  localBackupDirectory.standardizedFileURL,
              localRestoreBackups.contains(where: { $0.url == backup.url }) else {
            throw LocalProgressArchiveError.invalid
        }
        let archive = try LocalProgressArchive.decode(readBoundedData(from: backup.url))
        return try preview(archive, source: "Earlier local backup")
    }

    /// Only owners who first explicitly transferred the SAME anonymous
    /// profile can combine its divergent phone histories. Foreign profile
    /// identities or incomplete older histories are refused, not guessed.
    func previewLinkedDeviceMerge(from file: URL) throws -> NativeLinkedDevicePreview {
        let restore = try previewImportedProgress(from: file)
        let plan = try NativeLinkedDeviceMerge.propose(
            local: profile, incoming: restore.archive.profile,
            lessons: lessons, regions: regions)
        let candidateArchive = LocalProgressArchive(
            profile: plan.candidate, sourceLessonIDs: lessons.map(\.id))
        try verifyRestoreArchive(candidateArchive)
        return NativeLinkedDevicePreview(incoming: restore.archive,
                                         expectedLocalProfile: restore.expectedLocalProfile,
                                         source: "Linked device progress file",
                                         plan: plan)
    }

    /// Recomputes all original-source review, XP and region data from the two
    /// complete journals before applying ANY updates. The existing confirmed
    /// restore routine provides the private recoverable backup, disk-change
    /// checks and atomic replacement. No automatic CloudKit link is created.
    @discardableResult
    func applyLinkedDeviceMerge(_ preview: NativeLinkedDevicePreview) throws -> URL {
        try verifyRestoreArchive(preview.incoming)
        guard try encodedProfile(profile) == preview.expectedLocalProfile else {
            throw LocalProgressArchiveError.changedSincePreview
        }
        let updated = try NativeLinkedDeviceMerge.propose(
            local: profile, incoming: preview.incoming.profile,
            lessons: lessons, regions: regions)
        guard try encodedProfile(updated.candidate) ==
                encodedProfile(preview.plan.candidate) else {
            throw LocalProgressArchiveError.changedSincePreview
        }
        let archive = LocalProgressArchive(profile: updated.candidate,
                                           sourceLessonIDs: lessons.map(\.id))
        try verifyRestoreArchive(archive)
        let restore = LocalRestorePreview(archive: archive,
                                          expectedLocalProfile: preview.expectedLocalProfile,
                                          source: "Reviewed linked-device merge")
        return try restoreLocalProgress(restore)
    }

    /// User-confirmed FULL REPLACEMENT only. This deliberately cannot merge
    /// XP, account identity, tourist state or a CloudKit sync epoch.
    /// A recoverable verified backup is written BEFORE any replacement.
    @discardableResult
    func restoreLocalProgress(_ candidate: LocalRestorePreview) throws -> URL {
        try verifyRestoreArchive(candidate.archive)
        guard try encodedProfile(profile) == candidate.expectedLocalProfile else {
            throw LocalProgressArchiveError.changedSincePreview
        }
        if FileManager.default.fileExists(atPath: storageURL.path) {
            let diskBytes = try readBoundedData(from: storageURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard let diskProfile = try? decoder.decode(LocalLearner.self, from: diskBytes),
                  try encodedProfile(diskProfile) == candidate.expectedLocalProfile else {
                throw LocalProgressArchiveError.changedSincePreview
            }
        }
        // Refuse to replace an invalid existing profile with a seemingly good
        // incoming file. An archive must always be exportable for recovery.
        let current = LocalProgressArchive(profile: profile,
            sourceLessonIDs: lessons.map(\.id))
        try LocalRestoreValidation.validate(current, lessons: lessons, regions: regions,
            guided: guidedFoundations, touristUnits: touristUnits, core: coreJourney)
        let priorBytes = try current.encoded()
        let backupURL = localBackupDirectory.appendingPathComponent(
            "local-backup-" + UUID().uuidString + ".json")
        do {
            try FileManager.default.createDirectory(at: localBackupDirectory,
                                                    withIntermediateDirectories: true)
            try priorBytes.write(to: backupURL,
                                 options: [.atomic, .completeFileProtectionUnlessOpen])
            guard try readBoundedData(from: backupURL) == priorBytes else {
                throw LocalProgressArchiveError.backupFailed
            }
        } catch {
            throw LocalProgressArchiveError.backupFailed
        }
        // The imported learner identity and journal epoch are owner-chosen,
        // but never import the source phone's actor identity. The receiving
        // device keeps its own actor across all future attempts.
        var restored = candidate.archive.profile
        restored.deviceActorID = profile.deviceActorID ?? profile.localID
        do {
            try persist(restored)
        } catch {
            // The backup remains available even if an atomic replacement fails.
            throw LocalProgressArchiveError.restoreFailed
        }
        profile = restored
        saveError = nil
        return backupURL
    }

    /// A file export is a user-controlled plaintext copy of *local* learning
    /// only, not a CloudKit upload. An unreadable saved file is never silently
    /// replaced by a new anonymous profile.
    func makeLocalExport() throws -> LocalProgressArchiveDocument {
        guard canSave, catalogError == nil, saveError == nil else {
            throw LocalProgressArchiveError.unavailable
        }
        try profile.practiceJournal?.validateSource(
            lessons: lessons, regions: regions)
        let snapshot = LocalProgressArchive(profile: profile,
            sourceLessonIDs: lessons.map(\.id))
        return try LocalProgressArchiveDocument(archive: snapshot)
    }

    /// Explicit local-only reset. A new, empty profile is published ONLY
    /// after atomic replacement of the existing JSON has succeeded.
    /// A corrupt existing file is never overwritten by this operation.
    /// It does not delete any server-held family data or a user-exported copy.
    @discardableResult
    func resetLocalProgress() -> Bool {
        guard canSave else {
            saveError = "Saved progress needs recovery and has not been erased."
            return false
        }
        let fresh = LocalLearner()
        do {
            try persist(fresh)
            profile = fresh
            saveError = nil
            return true
        } catch {
            saveError = "Local progress could not be erased. The original saved file was left untouched."
            return false
        }
    }

    private func persist(_ value: LocalLearner) throws {
        let folder = storageURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder,
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let bytes = try encoder.encode(value)
        try bytes.write(to: storageURL, options: [.atomic, .completeFileProtectionUnlessOpen])
    }

    private func save() {
        guard canSave else { return }
        do {
            try persist(profile)
            saveError = nil
        } catch {
            saveError = "Progress could not be saved on this device. Check available storage."
        }
    }
}
