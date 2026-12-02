import Foundation

/// Shared, single-flight local model preparation. The task belongs to this
/// process-level loader, not a lesson or microphone take. A cancelled view
/// cannot invalidate a successful model load for another view.
@MainActor final class NativeSharedModelPreparation<Value> {
    enum Phase: Equatable { case idle, preparing, ready, failed }
    private let make: @MainActor () async throws -> Value
    private var value: Value?
    private var pending: (id: UUID, task: Task<Value, Error>)?
    private var prewarmRequested = false
    var onPhaseChange: ((Phase) -> Void)?
    private(set) var phase: Phase = .idle {
        didSet { if oldValue != phase { onPhaseChange?(phase) } }
    }

    init(make: @escaping @MainActor () async throws -> Value) {
        self.make = make
    }

    /// One speculative attempt per app process, only after an explicit Speak
    /// interaction. A later real assessment can retry a failed preparation.
    func prewarm() {
        guard !prewarmRequested, value == nil else { return }
        prewarmRequested = true
        Task { [weak self] in
            _ = try? await self?.ready()
        }
    }

    func ready() async throws -> Value {
        if let value { return value }
        if pending == nil {
            let make = self.make
            pending = (UUID(), Task { try await make() })
            phase = .preparing
        }
        // No suspension between creating and retaining the shared task.
        guard let request = pending else { throw CancellationError() }
        do {
            let prepared = try await request.task.value
            if pending?.id == request.id {
                value = prepared
                pending = nil
                phase = .ready
            }
            return prepared
        } catch {
            // An older failing waiter must not clear a newer retry.
            if pending?.id == request.id {
                pending = nil
                phase = .failed
            }
            throw error
        }
    }
}
