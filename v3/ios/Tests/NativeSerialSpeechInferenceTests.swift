import XCTest
@testable import PathToPolish

@MainActor final class NativeSerialSpeechInferenceTests: XCTestCase {
    func testCancelledWaiterCannotDecodeAndActiveInferenceNeverOverlaps() async throws {
        let gate = NativeSerialSpeechInference()
        let entered = expectation(description: "First inference entered")
        var release: CheckedContinuation<Void, Never>?
        var active = 0
        var maxActive = 0
        var calls: [Int] = []
        let first = Task {
            try await gate.run {
                active += 1
                maxActive = max(maxActive, active)
                calls.append(1)
                await withCheckedContinuation { continuation in
                    release = continuation
                    entered.fulfill()
                }
                active -= 1
                return 1
            }
        }
        await fulfillment(of: [entered], timeout: 5)
        let stale = Task {
            try await gate.run {
                calls.append(2)
                return 2
            }
        }
        let current = Task {
            try await gate.run {
                active += 1
                maxActive = max(maxActive, active)
                calls.append(3)
                active -= 1
                return 3
            }
        }
        stale.cancel()
        first.cancel()
        XCTAssertEqual(calls, [1])
        release?.resume()
        do { _ = try await first.value; XCTFail("Cancelled result must not publish") }
        catch is CancellationError {}
        do { _ = try await stale.value; XCTFail("Cancelled queued take must not run") }
        catch is CancellationError {}
        let result = try await current.value
        XCTAssertEqual(result,3)
        XCTAssertEqual(calls,[1,3])
        XCTAssertEqual(maxActive,1)
    }

    func testErrorReleasesGateForNextTake() async throws {
        enum Failure: Error { case expected }
        let gate = NativeSerialSpeechInference()
        do {
            _ = try await gate.run { () -> Int in throw Failure.expected }
            XCTFail("Expected failure")
        } catch Failure.expected {}
        let result = try await gate.run { 4 }
        XCTAssertEqual(result,4)
    }
}
