import SwiftUI
import UniformTypeIdentifiers

struct AppShell: View {
    @StateObject private var navigation = LearningNavigation()

    var body: some View {
        TabView(selection: $navigation.tab) {
            NavigationStack { HomeScreen() }
                .tabItem { Label("Home", systemImage: "house") }
                .tag(LearningTab.home)
            NavigationStack { LibraryScreen() }
                .tabItem { Label("Library", systemImage: "books.vertical") }
                .tag(LearningTab.library)
            NavigationStack(path: $navigation.practicePath) {
                ReviewScreen()
                    .navigationDestination(for: PracticeRoute.self) { route in
                        PracticeDestinationScreen(route: route)
                    }
            }
            .tabItem { Label("Practice", systemImage: "rectangle.stack") }
            .tag(LearningTab.practice)
            NavigationStack { PolandExpeditionView() }
                .tabItem { Label("Expedition", systemImage: "map") }
                .tag(LearningTab.expedition)
            NavigationStack { ProgressScreen() }
                .tabItem { Label("Progress", systemImage: "chart.bar") }
                .tag(LearningTab.progress)
        }
        .environmentObject(navigation)
        .tint(.indigo)
    }
}

struct PracticeDestinationScreen: View {
    let route: PracticeRoute
    @EnvironmentObject private var learner: LocalLearningStore

    var body: some View {
        switch route {
        case .lesson(let id):
            if let lesson = learner.lessons.first(where: { $0.id == id }) {
                if lesson.microDialogues?.isEmpty == false {
                    NativeDialoguePracticeScreen(lesson: lesson)
                } else {
                    LessonScreen(lesson: lesson)
                }
            } else {
                ContentUnavailableView("Lesson unavailable", systemImage: "exclamationmark.triangle")
            }
        case .guided(let id):
            if let step = learner.guidedFoundations.first(where: { $0.id == id }) {
                GuidedPracticeScreen(step: step)
            } else {
                ContentUnavailableView("Lesson unavailable", systemImage: "exclamationmark.triangle")
            }
        case .soundLab:
            SoundStudioScreen()
        case .scenarios:
            TouristUnitsScreen()
        case .adaptiveJourney(let afterNodeID):
            NativeAdaptiveJourneyScreen(afterNodeID: afterNodeID)
        case .adaptiveActivity(let nodeID):
            if let node = learner.unifiedJourney?.nodes.first(where: { $0.id == nodeID }) {
                adaptiveActivity(node.route)
            } else {
                ContentUnavailableView("Activity unavailable", systemImage: "exclamationmark.triangle")
            }
        }
    }

    @ViewBuilder private func adaptiveActivity(_ route: PracticeRoute) -> some View {
        switch route {
        case .guided(let id):
            if let step = learner.guidedFoundations.first(where: { $0.id == id }) {
                GuidedPracticeScreen(step: step, adaptiveJourney: true)
            } else {
                ContentUnavailableView("Activity unavailable", systemImage: "exclamationmark.triangle")
            }
        case .lesson(let id):
            if let lesson = learner.lessons.first(where: { $0.id == id }) {
                if lesson.microDialogues?.isEmpty == false {
                    NativeDialoguePracticeScreen(lesson: lesson, adaptiveJourney: true)
                } else {
                    LessonScreen(lesson: lesson, resumeAtNextUnseen: true, adaptiveJourney: true)
                }
            } else {
                ContentUnavailableView("Activity unavailable", systemImage: "exclamationmark.triangle")
            }
        default:
            ContentUnavailableView("Activity unavailable", systemImage: "exclamationmark.triangle")
        }
    }
}

struct HomeScreen: View {
    @State private var showingBuildInformation = false
    @EnvironmentObject private var learner: LocalLearningStore
    @EnvironmentObject private var navigation: LearningNavigation

    private var latestActivity: Date? {
        learner.profile.records.values.compactMap(\.lastAttempt).max()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Path to Polish")
                    .font(.largeTitle.bold())
                Text("Your learning today")
                    .foregroundStyle(.secondary)
                #if DEBUG
                NavigationLink {
                    NativeAudioChannelProbeScreen()
                } label: {
                    Label("Audio check · test headphones", systemImage: "headphones")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("debug.audio.channel-check")
                NavigationLink {
                    NativePronunciationTimingScreen()
                } label: {
                    Label("Pronunciation timing · developer", systemImage: "timer")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("debug.pronunciation.timing")
                NavigationLink {
                    NativeAcousticDeviceBenchmarkScreen()
                } label: {
                    Label("Acoustic runtime · developer", systemImage: "waveform.path")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("debug.acoustic.runtime")
                #endif

                if let message = learner.catalogError {
                    ContentUnavailableView("Lessons unavailable",
                                           systemImage: "exclamationmark.triangle",
                                           description: Text(message))
                } else {
                    HStack(spacing: 12) {
                        homeMetric("\(NativeHomeSnapshot.todayXP(learner: learner))",
                                   "Today's XP", icon: "star")
                        homeMetric(NativeHomeSnapshot.todayAttempts(learner: learner)
                                   .map(String.init) ?? "—",
                                   "Today's attempts", icon: "checkmark.circle")
                    }
                    HStack(spacing: 12) {
                        homeMetric("\(learner.dueReviews.count)", "Reviews due",
                                   icon: "arrow.clockwise")
                        homeMetric("\(learner.activeGuidedSteps.count + learner.activePracticeLessons.count)",
                                   "Open sets", icon: "bookmark")
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Continue your journey").font(.headline)
                        let stops = learner.expeditionStops
                        if !stops.isEmpty {
                            let next = stops.first { !$0.complete }
                            HStack(alignment:.center,spacing:10) {
                                Image(systemName:next == nil ? "checkmark.seal.fill" : "location.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(Color(red:0.20,green:0.49,blue:0.36))
                                VStack(alignment:.leading,spacing:3) {
                                    Text(next.map { "Travelling to " + $0.destination.name } ?? "Mazowieckie explored")
                                        .font(.subheadline.weight(.semibold))
                                    Text("\(stops.filter(\.complete).count) of \(stops.count) destinations reached")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button { navigation.tab = .expedition } label: {
                                    Image(systemName:"map").frame(width:44,height:44)
                                }
                                .buttonStyle(.bordered)
                                .accessibilityLabel("Open learning expedition map")
                            }
                        }
                        if learner.unifiedJourneyStepsTotal > 0 {
                            ProgressView(value: Double(learner.adaptiveJourneyCoveredCount),
                                         total: Double(learner.unifiedJourneyStepsTotal))
                            Text("\(learner.adaptiveJourneyCoveredCount) of \(learner.unifiedJourneyStepsTotal) Journey 1 activities covered")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        if let route = learner.homeLearningRoute {
                            switch route {
                            case .guided(let step):
                                Text(step.title).font(.title2.weight(.semibold))
                                Text(step.stage).foregroundStyle(.secondary)
                                Button {
                                    navigation.openPractice(.adaptiveJourney(afterNodeID: nil))
                                } label: {
                                    Label("Continue in Practice", systemImage: "arrow.right")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                            case .core(let lesson):
                                Text(lesson.title).font(.title2.weight(.semibold))
                                Text("Your next original course lesson").foregroundStyle(.secondary)
                                Button {
                                    navigation.openPractice(.adaptiveJourney(afterNodeID: nil))
                                } label: {
                                    Label("Continue in Practice", systemImage: "arrow.right")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        } else {
                            if learner.unifiedJourney != nil {
                                Button {
                                    navigation.openPractice(.adaptiveJourney(afterNodeID: nil))
                                } label: {
                                    Label("Continue in Practice", systemImage: "arrow.right")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                            } else {
                                Text("Open Practice to begin a lesson.")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.4),
                                in: RoundedRectangle(cornerRadius: 18))

                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Recent activity").font(.headline)
                            Spacer()
                            Button("Open Practice") { navigation.showPractice() }
                        }
                        let recent = NativeHomeSnapshot.recent(learner: learner)
                        if recent.isEmpty {
                            if let latestActivity {
                                Text("Last saved practice · " + latestActivity.formatted(
                                    date: .abbreviated, time: .shortened))
                                    .font(.subheadline).foregroundStyle(.secondary)
                            } else {
                                Text("Completed activities will appear here.")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        } else {
                            ForEach(recent) { event in
                                HStack(spacing: 10) {
                                    Image(systemName: event.mode.symbol)
                                        .foregroundStyle(.indigo)
                                        .frame(width: 24)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(event.polish).font(.subheadline.weight(.medium))
                                        Text(event.mode.label + " · " + event.at.formatted(
                                            date: .abbreviated, time: .shortened))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.25),
                                in: RoundedRectangle(cornerRadius: 16))

                }
                if let error = learner.saveError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.red)
                }
            }
            .padding()
        }
        .navigationTitle("Home")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingBuildInformation = true
                } label: {
                    Label("About", systemImage: "info.circle")
                }
                .accessibilityIdentifier("about.installed-build")
            }
        }
        .sheet(isPresented: $showingBuildInformation) {
            NavigationStack {
                Form {
                    Section("Installed build · this iPhone") {
                        LabeledContent("Git commit") {
                            Text((Bundle.main.object(
                                forInfoDictionaryKey: "AppGitCommit"
                            ) as? String).flatMap { $0.isEmpty ? nil : $0 }
                                 ?? "UNSTAMPED")
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                        LabeledContent("Build version") {
                            Text((Bundle.main.object(
                                forInfoDictionaryKey: "CFBundleVersion"
                            ) as? String) ?? "Unavailable")
                                .font(.caption.monospaced())
                        }
                        Text("This reports the installed executable, not GitHub's main branch or CI status. UNSTAMPED builds are not eligible for physical acceptance.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .navigationTitle("About Path to Polish")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showingBuildInformation = false }
                    }
                }
            }
        }
    }

    private func homeMetric(_ value: String, _ label: String,
                            icon: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Image(systemName: icon).foregroundStyle(.indigo)
            Text(value).font(.title2.bold()).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .background(.quaternary.opacity(0.25),
                    in: RoundedRectangle(cornerRadius: 14))
    }
}

struct LibraryScreen: View {
    @EnvironmentObject private var learner: LocalLearningStore
    @EnvironmentObject private var navigation: LearningNavigation
    @State private var query = ""

    private var journeys: [NativeJourneyCollection] {
        NativeJourneyCatalog.collections(
            course: learner.course,
            placements: learner.coreJourney?.placements ?? [:])
    }

    private func matches(_ lesson: Lesson) -> Bool {
        query.isEmpty || lesson.title.localizedCaseInsensitiveContains(query) ||
            (lesson.description?.localizedCaseInsensitiveContains(query) ?? false)
    }

    var body: some View {
        List {
            if let error = learner.catalogError {
                Section { Text(error).foregroundStyle(.red) }
            }
            if query.isEmpty || "Journey 1 · First words to conversations".localizedCaseInsensitiveContains(query) {
                Section("Your learning journey") {
                    NavigationLink {
                    NativeUnifiedJourneyOverviewScreen()
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Journey 1 · First words to conversations",
                              systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                            .font(.headline)
                        Text("\(learner.adaptiveJourneyCoveredCount) of \(learner.unifiedJourneyStepsTotal) activities covered in order")
                            .font(.subheadline).foregroundStyle(.secondary)
                        ProgressView(value: Double(learner.adaptiveJourneyCoveredCount),
                                     total: Double(max(learner.unifiedJourneyStepsTotal, 1)))
                    }
                    .padding(.vertical, 6)
                }
            }
            }
            if !query.isEmpty, let journey = learner.unifiedJourney {
                let matches = journey.chapters.filter {
                    $0.title.localizedCaseInsensitiveContains(query) ||
                    $0.description.localizedCaseInsensitiveContains(query) ||
                    $0.nodes.contains(where: {
                        $0.title.localizedCaseInsensitiveContains(query)
                    })
                }
                if !matches.isEmpty {
                    Section("Journey 1 matches") {
                        ForEach(matches) { chapter in
                            NavigationLink {
                                NativeUnifiedJourneyChapterScreen(chapter: chapter)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(chapter.title).font(.headline)
                                    Text("\(chapter.nodes.count) activities")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            Section("Further journeys") {
                ForEach(journeys.filter { journey in
                    journey.lessons.allSatisfy {
                        learner.coreJourney?.placements[$0.id]?.journey != 1
                    }
                }) { journey in
                    if query.isEmpty ||
                        journey.title.localizedCaseInsensitiveContains(query) ||
                        journey.lessons.contains(where: matches) {
                        NavigationLink {
                            JourneyCollectionScreen(collection: journey)
                        } label: {
                            let progress = NativeJourneyCatalog.snapshot(
                                journey, records: learner.profile.records)
                            VStack(alignment: .leading, spacing: 7) {
                                Text(journey.title).font(.headline)
                                Text("\(journey.lessons.count) lessons · \(progress.practisedLessons) practised")
                                    .font(.subheadline).foregroundStyle(.secondary)
                                ProgressView(value: Double(progress.practisedLessons),
                                             total: Double(max(1, progress.totalLessons)))
                                HStack {
                                    Text("\(progress.startedLessons) started")
                                    Spacer()
                                    Text(progress.objectivePercentage.map {
                                        "Matching accuracy \($0)%"
                                    } ?? progress.recallPercentage.map {
                                        "Self-rated recall \($0)%"
                                    } ?? "Recall not assessed")
                                }
                                .font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            Section("Extras") {
                Button {
                    navigation.openPractice(.soundLab)
                } label: {
                    Label("Alphabet and Sound Lab", systemImage: "waveform")
                }
                Button {
                    navigation.openPractice(.scenarios)
                } label: {
                    Label("Everyday scenarios", systemImage: "figure.walk")
                }
                ForEach(learner.explore.filter(matches)) { lesson in
                    Button {
                        navigation.openPractice(.lesson(lesson.id))
                    } label: {
                        LessonRow(lesson: lesson)
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "Find a journey or lesson")
        .navigationTitle("Library")
    }
}

struct JourneyCollectionScreen: View {
    let collection: NativeJourneyCollection
    @EnvironmentObject private var learner: LocalLearningStore
    @EnvironmentObject private var navigation: LearningNavigation

    var body: some View {
        List {
            Section {
                let progress = NativeJourneyCatalog.snapshot(
                    collection, records: learner.profile.records)
                LabeledContent("Lessons practised",
                               value: "\(progress.practisedLessons) / \(progress.totalLessons)")
                if let score = progress.objectivePercentage {
                    LabeledContent("Matching accuracy", value: "\(score)%")
                } else if let score = progress.recallPercentage {
                    LabeledContent("Self-rated recall", value: "\(score)%")
                } else {
                    Text("Recall not assessed yet")
                        .foregroundStyle(.secondary)
                }
            }
            Section("Lessons") {
                ForEach(collection.lessons) { lesson in
                    Button {
                        navigation.openPractice(.lesson(lesson.id))
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            LessonRow(lesson: lesson)
                            let count = lesson.items.filter { item in
                                PracticeMode.allCases.contains { mode in
                                    (learner.profile.records[mode.rawValue + ":" + item.id]?.attempts ?? 0) > 0
                                }
                            }.count
                            Text("\(count) / \(lesson.items.count) items practised")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle(collection.title)
    }
}

struct LessonRow: View {
    let lesson: Lesson

    private var symbol: String {
        switch lesson.kind {
        case "sounds": return "waveform"
        case "reading": return "text.book.closed"
        default: return "character.book.closed"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(lesson.stageRank == 0 ? .teal : (lesson.stageRank == 1 ? .indigo : .orange))
                .frame(width: 34, height: 42)
            VStack(alignment: .leading, spacing: 3) {
                Text(lesson.title)
                    .font(.body.weight(.semibold))
                Text("\(lesson.items.count) items")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .contentShape(Rectangle())
        .padding(.vertical, 5)
    }
}

private struct DueReviewGroup: Identifiable {
    let lesson: Lesson
    let items: [LessonItem]
    var id: String { lesson.id }
}

struct ReviewScreen: View {
    @EnvironmentObject private var learner: LocalLearningStore

    private var reinforcement: [NativeJourneyReinforcementCard] {
        guard let journey = learner.unifiedJourney,
              let core = learner.coreJourney else { return [] }
        return NativeJourneyReinforcementQueue.snapshot(
            journey: journey, guided: learner.guidedFoundations,
            core: core, lessons: learner.lessons,
            records: learner.profile.records)
    }

    private var dueGroups: [DueReviewGroup] {
        learner.lessons.filter { $0.kind != "reading" }.compactMap { lesson in
            let due = lesson.items.filter { item in
                guard let at = learner.record(for: item, mode: .learn).nextReview else { return false }
                return at <= Date()
            }
            return due.isEmpty ? nil : DueReviewGroup(lesson: lesson, items: due)
        }
    }

    var body: some View {
        List {
            if let error = learner.catalogError {
                Section { Text(error).foregroundStyle(.red) }
            }
            if learner.unifiedJourney != nil {
                let pending = learner.adaptiveJourneyNextNode
                Section("Continue Journey 1") {
                    NavigationLink(value: PracticeRoute.adaptiveJourney(afterNodeID: nil)) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(pending?.title ?? "Reinforce your learning").font(.headline)
                            Text("\(learner.adaptiveJourneyCoveredCount) of \(learner.unifiedJourneyStepsTotal) activities covered")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("Test what you have learned") {
                NavigationLink {
                    NativeFocusedAssessmentMenu()
                } label: {
                    Label("Focused tests", systemImage: "checklist")
                }
            }
            if !reinforcement.isEmpty {
                Section("Reinforce earlier learning") {
                    NavigationLink {
                        NativeJourneyReinforcementScreen(cards: reinforcement)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Label("Review \(reinforcement.count) familiar words",
                                  systemImage: "arrow.triangle.2.circlepath")
                                .font(.headline)
                            Text("Original recordings and meanings from previous chapters · optional")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("Your active learning sets") {
                if learner.activeGuidedSteps.isEmpty && learner.activePracticeLessons.isEmpty {
                    Text("Choose a lesson in Library to begin. You can pause and return to several sets.")
                        .foregroundStyle(.secondary)
                }
                ForEach(learner.activeGuidedSteps) { step in
                    NavigationLink(value: PracticeRoute.guided(step.id)) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(step.title).font(.headline)
                            Text("\(learner.guidedPractisedCount(step)) of \(step.items.count) phrases practised")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                ForEach(learner.activePracticeLessons) { lesson in
                    NavigationLink(value: PracticeRoute.lesson(lesson.id)) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(lesson.title).font(.headline)
                            let tried = lesson.items.filter { item in
                                PracticeMode.allCases.contains { mode in
                                    (learner.profile.records[mode.rawValue + ":" + item.id]?.attempts ?? 0) > 0
                                }
                            }.count
                            Text("\(tried) of \(lesson.items.count) items practised")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if !dueGroups.isEmpty {
                Section {
                    NavigationLink {
                        NativeDailyReviewSessionScreen(cards:
                            NativeDailyReviewQueue.snapshot(
                                lessons: learner.lessons,
                                records: learner.profile.records, now: Date()))
                    } label: {
                        Label("Review up to \(min(learner.dueReviews.count, NativeDailyReviewQueue.batchLimit)) due",
                              systemImage: "rectangle.stack.fill")
                    }
                }
                Section("Scheduled review") {
                    ForEach(dueGroups) { group in
                        NavigationLink {
                            LessonScreen(lesson: group.lesson, preferredMode: .learn,
                                         dueItemIDs: group.items.map(\.id))
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(group.lesson.title).font(.headline)
                                Text("\(group.items.count) due")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } else {
                Section {
                    Text("Nothing due yet. New reviews appear after real learning attempts.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Practice")
    }
}

/// Personal learning results live here. Account/storage administration is
/// accessible one level deeper; it must never displace the actual progress UI.
struct ProgressScreen: View {
    @EnvironmentObject private var learner: LocalLearningStore

    var body: some View {
        List {
            Section("Learning") {
                LabeledContent("Forward journey",
                               value: "\(learner.adaptiveJourneyCoveredCount) / \(learner.unifiedJourneyStepsTotal)")
                ProgressView(value: Double(learner.adaptiveJourneyCoveredCount),
                             total: Double(max(learner.unifiedJourneyStepsTotal, 1)))
                let events = learner.profile.practiceJournal?.events ?? []
                let introduced = NativeLearningProgressSnapshot.introducedVocabulary(
                    lessons:learner.lessons,records:learner.profile.records,
                    explicitIntroductions:learner.openBookIntroducedIDs)
                LabeledContent("Vocabulary introduced",value:String(introduced))
                LabeledContent("Practice attempts", value: String(learner.attempts))
                LabeledContent("Skills to revisit",value:String(NativeAdaptiveRemediation.latestMisses(events:events).count))
                Text("Study advances the journey. Retrieval results guide what returns for practice.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Measured skills") {
                let events = learner.profile.practiceJournal?.events ?? []
                ForEach(NativeFocusedAssessmentKind.allCases) { kind in
                    HStack {
                        Label(kind.title,systemImage:kind.symbol)
                        Spacer()
                        if let results = NativeFocusedAssessmentSummary.results(kind:kind,events:events) {
                            Text(kind.isRecordedSpeech ? "\(results.answered) recorded" :
                                "\(results.correct)/\(results.answered) correct")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        } else {
                            Text("Not assessed").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Text("Speaking counts are practice records, not acoustic accuracy. Answer counts include genuine submitted retrieval checks only.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let journey = learner.unifiedJourney, let core = learner.coreJourney {
                Section("Journey 1 chapters") {
                    ForEach(journey.chapters) { chapter in
                        let state = NativeAdaptiveJourneyPlan.coverage(chapter,journey:journey,
                            guided:learner.guidedFoundations,core:core,records:learner.profile.records,
                            explicitIntroductions:learner.openBookIntroducedIDs)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(chapter.title).font(.subheadline.weight(.semibold))
                                Spacer()
                                Text("\(state.covered) / \(chapter.nodes.count)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            ProgressView(value: Double(state.covered),
                                         total: Double(max(chapter.nodes.count, 1)))
                            if let score = journey.matchingAccuracy(
                                for: chapter, records: learner.profile.records) {
                                Text("Learn answer accuracy \(score)%")
                                    .font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("No measured Learn answers yet")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            Section("Personal expedition") {
                LabeledContent("Effort XP", value: String(learner.expedition.totalXP))
                LabeledContent("Regions unlocked",
                               value: "\(learner.expedition.unlocked.count) / 16")
                Text("Personal XP is distinct from optional server-authoritative family scores.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Data and backups") {
                NavigationLink {
                    NativeDataAndAccountScreen()
                } label: {
                    Label("Storage and local backups",
                          systemImage: "person.crop.circle")
                }
            }
        }
        .navigationTitle("Progress")
    }
}

struct NativeDataAndAccountScreen: View {
    @EnvironmentObject private var learner: LocalLearningStore
    @State private var showExporter = false
    @State private var exportDocument: LocalProgressArchiveDocument?
    @State private var confirmLocalErase = false
    @State private var confirmDeleteBackups = false
    @State private var showImporter = false
    @State private var combineLinkedImport = false
    @State private var pendingRestore: LocalRestorePreview?
    @State private var pendingLinkedMerge: NativeLinkedDevicePreview?
    @State private var storageMessage: String?

    var body: some View {
        Form {
            Section("On this iPhone") {
                LabeledContent("Items studied", value: "\(learner.completedItems)")
                LabeledContent("Practice attempts", value: "\(learner.attempts)")
                LabeledContent("Reviews due", value: "\(learner.dueReviews.count)")
                LabeledContent("Personal XP", value: "\(learner.expedition.totalXP)")
            }
            Section("Storage") {
                Label("Learning works offline", systemImage: "iphone")
                Text("Progress is saved privately on this device. CloudKit backup and automatic family sharing are not enabled.")
                    .foregroundStyle(.secondary)
                Button {
                    do {
                        exportDocument = try learner.makeLocalExport()
                        storageMessage = nil
                        showExporter = true
                    } catch {
                        storageMessage = error.localizedDescription
                    }
                } label: {
                    Label("Export local progress", systemImage: "square.and.arrow.up")
                }
                Text("The exported JSON contains your local learning record and history, not your password, microphone recordings or family account. Keep the file private.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button {
                    storageMessage = nil
                    combineLinkedImport = false
                    showImporter = true
                } label: {
                    Label("Restore progress from a file", systemImage: "square.and.arrow.down")
                }
                Button {
                    storageMessage = nil
                    combineLinkedImport = true
                    showImporter = true
                } label: {
                    Label("Combine linked-device progress", systemImage: "arrow.triangle.merge")
                }
                Text("To link a second iPhone, first explicitly Restore a copy of this learner's exported file there. After each phone has practised, exchange an export and choose Combine. Different anonymous learners cannot be combined.")
                    .font(.footnote).foregroundStyle(.secondary)
                if !learner.localRestoreBackups.isEmpty {
                    ForEach(Array(learner.localRestoreBackups.prefix(5))) { backup in
                        Button {
                            do {
                                pendingRestore = try learner.previewLocalBackup(backup)
                                storageMessage = nil
                            } catch {
                                storageMessage = error.localizedDescription
                            }
                        } label: {
                            Label("Earlier backup · " + backup.savedAt.formatted(
                                date: .abbreviated, time: .shortened),
                                systemImage: "clock.arrow.circlepath")
                        }
                    }
                }
                Text("Restore replaces local progress, while Combine merges only two verified copies of the same explicitly transferred learner. Both require confirmation and first save a recoverable local backup; neither connects an account or iCloud.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .font(.footnote).foregroundStyle(.secondary)
                if !learner.localRestoreBackups.isEmpty {
                    Button(role: .destructive) {
                        confirmDeleteBackups = true
                    } label: {
                        Label("Delete saved restore backups", systemImage: "trash.slash")
                    }
                }
                Button(role: .destructive) {
                    confirmLocalErase = true
                } label: {
                    Label("Erase local learning progress", systemImage: "trash")
                }
                if let error = learner.saveError {
                    Text(error).foregroundStyle(.red)
                }
                if let storageMessage {
                    Text(storageMessage).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Data and backups")
        .fileExporter(isPresented: $showExporter, document: exportDocument,
                      contentType: .json, defaultFilename: "PathToPolish-Progress") { result in
            switch result {
            case .success:
                storageMessage = "Export saved to the location you selected."
            case .failure(let error):
                storageMessage = "Export could not be saved: " + error.localizedDescription
            }
            exportDocument = nil
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json],
                      allowsMultipleSelection: false) { result in
            do {
                let files = try result.get()
                guard let file = files.first else {
                    throw LocalProgressArchiveError.invalid
                }
                if combineLinkedImport {
                    pendingLinkedMerge = try learner.previewLinkedDeviceMerge(from: file)
                } else {
                    pendingRestore = try learner.previewImportedProgress(from: file)
                }
                storageMessage = nil
            } catch {
                storageMessage = error.localizedDescription
            }
        }
        .sheet(item: $pendingRestore) { candidate in
            LocalRestoreReviewSheet(candidate: candidate,
                currentAttempts: learner.attempts,
                currentXP: learner.expedition.totalXP) {
                    let backup = try learner.restoreLocalProgress(candidate)
                    storageMessage = "Progress restored. Previous progress saved to a local backup."
                    return backup
                }
        }
        .sheet(item: $pendingLinkedMerge) { candidate in
            NativeLinkedMergeReviewSheet(review: candidate,
                currentXP: learner.expedition.totalXP) {
                    let backup = try learner.applyLinkedDeviceMerge(candidate)
                    storageMessage = "Linked-device history combined. Your earlier on-device progress is preserved as a private restore backup."
                    return backup
                }
        }
        .alert("Erase learning progress from this iPhone?",
               isPresented: $confirmLocalErase) {
            Button("Erase local progress", role: .destructive) {
                if learner.resetLocalProgress() {
                    storageMessage = "Local learning progress was erased on this iPhone."
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This clears the active local learning profile. Previously saved restore backups remain recoverable until you delete them separately. Exported files and family-server records are not affected.")
        }
        .confirmationDialog("Delete saved local restore backups?",
            isPresented: $confirmDeleteBackups, titleVisibility: .visible) {
            Button("Delete restore backups", role: .destructive) {
                do {
                    let count = try learner.deleteLocalRestoreBackups()
                    storageMessage = "\(count) local restore backup(s) deleted. Current progress and exported files were not changed."
                } catch {
                    storageMessage = "Some backups could not be deleted: " + error.localizedDescription
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("These private recovery copies will not be recoverable after deletion. This does not erase your current learner profile or exports stored outside the app.")
        }
    }
}
