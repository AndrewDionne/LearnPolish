import Foundation

/// A receipt is only a confirmed open-book presentation. The journal
/// remains the sole source of objective answers and active missed skills.
enum NativeAdaptiveRemediation {
    static let maximumReceipts = 482 * 4

    static func latestMisses(events: [NativePracticeEvent]) -> [String: NativePracticeEvent] {
        var latest = [NativeAdaptiveJourneyPlan.SkillKey: NativePracticeEvent]()
        for event in events.sorted(by: NativePracticeJournal.eventOrder) {
            guard let kind = NativeAdaptiveJourneyPlan.objectiveKinds.first(where: {
                $0.evidence == event.evidence && $0.mode == event.mode
            }), event.outcome == .understood || event.outcome == .needsPractice else { continue }
            latest[.init(itemID: event.itemID, kind: kind)] = event
        }
        var result = [String: NativePracticeEvent]()
        for event in latest.values where event.outcome == .needsPractice {
            result[event.id.uuidString] = event
        }
        return result
    }

    /// Keep a confirmed study of the current missed skill across explicitly
    /// linked devices. Earliest genuine study is sufficient to anchor its
    /// cooldown; a later independently answered question supersedes it.
    static func merged(_ local: [String:Date]?, _ incoming:[String:Date]?,
                       events:[NativePracticeEvent]) -> [String:Date]? {
        guard local != nil || incoming != nil else { return nil }
        let active = latestMisses(events:events)
        return (local ?? [:]).merging(incoming ?? [:]) { min($0,$1) }
            .filter { active[$0.key] != nil }
    }

    /// Historical receipts may remain after a subsequent answer until the
    /// next study prunes them. They cannot resolve a miss or confer credit.
    static func valid(_ receipts: [String: Date]?, events: [NativePracticeEvent],
                      latest: Date? = nil) -> Bool {
        guard let receipts else { return true }
        guard receipts.count <= maximumReceipts else { return false }
        let relevant = Set(receipts.keys)
        var misses = [String: NativePracticeEvent]()
        for event in events where relevant.contains(event.id.uuidString) {
            guard event.outcome == .needsPractice,
                  NativeAdaptiveJourneyPlan.objectiveKinds.contains(where: {
                      $0.evidence == event.evidence && $0.mode == event.mode
                  }) else { continue }
            misses[event.id.uuidString] = event
        }
        return receipts.allSatisfy { key, date in
            guard let event = misses[key], date.timeIntervalSince1970.isFinite,
                  date >= event.at else { return false }
            return latest.map { date <= $0 } ?? true
        }
    }
}
