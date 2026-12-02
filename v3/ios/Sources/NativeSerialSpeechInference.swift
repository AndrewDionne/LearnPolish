import Foundation

/// A process-shared recognizer must never decode two microphone takes at
/// once. Cancellation cannot guarantee that an underlying async inference
/// has already stopped. Release only when the actual operation returns.
@MainActor final class NativeSerialSpeechInference {
    private var active = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func run<Value>(_ operation: @MainActor () async throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        if active {
            await withCheckedContinuation { continuation in
                waiters.append(continuation)
            }
        } else {
            active = true
        }
        defer {
            if waiters.isEmpty {
                active = false
            } else {
                waiters.removeFirst().resume()
            }
        }
        // A superseded recording waiting behind another take must not run.
        try Task.checkCancellation()
        let result = try await operation()
        try Task.checkCancellation()
        return result
    }
}
