import Foundation

/// Deliberately confirmed open-book exposure is navigation metadata, not
/// an attempt or a grade. Preserve legacy recorded/learned introductions.
enum NativeOpenBookIntroductions {
    static func contains(_ id: String, records: [String: PracticeRecord],
                         explicitIDs: Set<String>) -> Bool {
        explicitIDs.contains(id) ||
            (records["speak:" + id]?.attempts ?? 0) > 0 ||
            (records["learn:" + id]?.attempts ?? 0) > 0
    }

    static func valid(_ confirmations: [String: Date]?, lessons: [Lesson],
                      latest: Date? = nil) -> Bool {
        guard let confirmations else { return true }
        let eligible = Set(lessons.filter { $0.kind == "vocabulary" }.flatMap(\.items).map(\.id))
        return confirmations.count <= eligible.count && confirmations.allSatisfy { entry in
            eligible.contains(entry.key) && entry.value.timeIntervalSince1970.isFinite &&
                (latest.map { end in entry.value <= end } ?? true)
        }
    }

    static func merged(_ local: [String: Date]?, _ incoming: [String: Date]?) -> [String: Date]? {
        guard local != nil || incoming != nil else { return nil }
        return (local ?? [:]).merging(incoming ?? [:]) { min($0, $1) }
    }
}
