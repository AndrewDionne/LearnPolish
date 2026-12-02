import Foundation

/// A temporary sound discrimination exercise, never a pronunciation grade,
/// course completion, XP award, or persistent mastery record.
struct NativeSoundEarRound {
    private(set) var questions: [NativeSoundRecord]
    private(set) var position = 0
    private(set) var choice: String?
    private(set) var heard = false
    private(set) var correct = 0
    private(set) var missedIDs = Set<String>()
    private(set) var generation = UUID()

    init(questions: [NativeSoundRecord]) {
        self.questions = questions
    }

    var current: NativeSoundRecord? {
        questions.indices.contains(position) ? questions[position] : nil
    }
    var finished: Bool { current == nil }
    var answered: Int { position + (choice == nil ? 0 : 1) }
    var missed: [NativeSoundRecord] { questions.filter { missedIDs.contains($0.id) } }

    mutating func playbackStarted(success: Bool, generation: UUID) {
        guard generation == self.generation, current != nil, choice == nil else { return }
        if success { heard = true }
    }

    @discardableResult
    mutating func answer(_ groupID: String, allowedGroups: Set<String>) -> Bool {
        guard heard, choice == nil, let card = current, let expected = card.groupId,
              allowedGroups.contains(groupID), allowedGroups.contains(expected) else { return false }
        choice = groupID
        if groupID == expected { correct += 1 }
        else { missedIDs.insert(card.id) }
        return true
    }

    mutating func advance() {
        guard current != nil, choice != nil else { return }
        position += 1
        choice = nil
        heard = false
        generation = UUID()
    }
}
