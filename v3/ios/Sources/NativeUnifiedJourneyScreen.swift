import SwiftUI

/// A browse-only view of one source-validated Journey 1. Lesson screens
/// belong in Practice; opening any activity switches to that tab.
/// No locks, synthetic grade or duplicated lesson / source item is created.
struct NativeUnifiedJourneyOverviewScreen: View {
    @EnvironmentObject private var learner: LocalLearningStore
    @EnvironmentObject private var navigation: LearningNavigation

    var body: some View {
        List {
            if let journey = learner.unifiedJourney,
               let core = learner.coreJourney {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("First words to practical conversations")
                            .font(.title3.weight(.semibold))
                        let complete = learner.adaptiveJourneyCoveredCount
                        let count = learner.unifiedJourneyStepsTotal
                        ProgressView(value: Double(complete),
                                     total: Double(max(count, 1)))
                        Text("\(complete) of \(count) activities covered in order")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if let next = learner.adaptiveJourneyNextNode {
                            Button {
                                navigation.openPractice(.adaptiveJourney(afterNodeID: nil))
                            } label: {
                                Label("Continue: \(next.title)", systemImage: "arrow.right")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.borderedProminent)
                        } else {
                            Button {
                                navigation.openPractice(.adaptiveJourney(afterNodeID: nil))
                            } label: {
                                Label("Continue", systemImage: "arrow.right")
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding(.vertical, 5)
                }
                ForEach(Array(journey.chapters.enumerated()), id: \.element.id) { pair in
                    let chapter = pair.element
                    Section("Chapter \(pair.offset + 1)") {
                        NavigationLink {
                            NativeUnifiedJourneyChapterScreen(chapter: chapter)
                        } label: {
                            let progress = NativeAdaptiveJourneyPlan.coverage(chapter,journey:journey,
                                guided:learner.guidedFoundations,core:core,records:learner.profile.records,
                                explicitIntroductions:learner.openBookIntroducedIDs)
                            VStack(alignment: .leading, spacing: 7) {
                                Text(chapter.title).font(.headline)
                                Text(chapter.description)
                                    .font(.subheadline).foregroundStyle(.secondary)
                                ProgressView(value: Double(progress.covered),
                                             total: Double(max(chapter.nodes.count, 1)))
                                HStack {
                                    Text("\(progress.covered) / \(chapter.nodes.count) covered")
                                    Spacer()
                                    if let accuracy = journey.matchingAccuracy(
                                        for: chapter, records: learner.profile.records) {
                                        Text("Learn answers \(accuracy)%")
                                    } else {
                                        Text("\(progress.started) started")
                                    }
                                }
                                .font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 5)
                        }
                    }
                }
            } else {
                ContentUnavailableView("Journey unavailable",
                                       systemImage: "exclamationmark.triangle",
                                       description: Text(learner.catalogError ??
                                                         "Source validation has not completed."))
            }
        }
        .navigationTitle("Journey 1")
    }
}

struct NativeUnifiedJourneyChapterScreen: View {
    let chapter: NativeUnifiedJourneyChapter

    @EnvironmentObject private var learner: LocalLearningStore
    @EnvironmentObject private var navigation: LearningNavigation

    var body: some View {
        List {
            Section {
                Text(chapter.description).foregroundStyle(.secondary)
                if let journey = learner.unifiedJourney,
                   let core = learner.coreJourney {
                    let progress = NativeAdaptiveJourneyPlan.coverage(chapter,journey:journey,
                        guided:learner.guidedFoundations,core:core,records:learner.profile.records,
                        explicitIntroductions:learner.openBookIntroducedIDs)
                    LabeledContent("Activities covered",
                                   value: "\(progress.covered) / \(chapter.nodes.count)")
                    if let matching = journey.matchingAccuracy(
                        for: chapter, records: learner.profile.records) {
                        LabeledContent("Learn answer accuracy", value: "\(matching)%")
                    } else {
                        Text("No measured Learn answers yet")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Section("Learning activities") {
                ForEach(chapter.nodes) { node in
                    Button {
                        navigation.openPractice(node.route)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: node.route.isGuided
                                  ? "character.book.closed" : "book")
                                .foregroundStyle(.indigo)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(node.title).font(.headline)
                                    .foregroundStyle(.primary)
                                Text(node.descriptor)
                                    .font(.caption).foregroundStyle(.secondary)
                                if let journey = learner.unifiedJourney,
                                   let core = learner.coreJourney {
                                    let progress = NativeAdaptiveJourneyPlan.coverage(node,journey:journey,
                                        guided:learner.guidedFoundations,core:core,records:learner.profile.records,
                                        explicitIntroductions:learner.openBookIntroducedIDs)
                                    Text(progress.complete ? "Covered" :
                                         progress.started ? "In progress" : "Not yet studied")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 7)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle(chapter.title)
    }
}

private extension PracticeRoute {
    var isGuided: Bool {
        if case .guided = self { return true }
        return false
    }
}
