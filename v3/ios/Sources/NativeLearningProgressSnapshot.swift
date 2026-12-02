import Foundation

/// Read-only source-backed display projection; no additional progress ledger.
enum NativeLearningProgressSnapshot {
    static func introducedVocabulary(lessons:[Lesson],records:[String:PracticeRecord],
                                     explicitIntroductions:Set<String>) -> Int {
        let ids = Set(lessons.filter { $0.kind == "vocabulary" }.flatMap(\.items).map(\.id))
        return ids.filter {
            NativeOpenBookIntroductions.contains($0,records:records,explicitIDs:explicitIntroductions)
        }.count
    }
}
