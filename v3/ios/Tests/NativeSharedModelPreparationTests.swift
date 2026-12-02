import XCTest
@testable import PathToPolish

@MainActor final class NativeSharedModelPreparationTests: XCTestCase {
    func testPrewarmAndConcurrentReviewShareOneLoadEvenIfWaiterCancelled() async throws {
        var calls = 0
        let loader = NativeSharedModelPreparation<Int> {
            calls += 1
            try await Task.sleep(nanoseconds: 20_000_000)
            return 7
        }
        var phases: [NativeSharedModelPreparation<Int>.Phase] = []
        loader.onPhaseChange = { phases.append($0) }
        XCTAssertEqual(loader.phase, .idle)
        loader.prewarm()
        loader.prewarm()
        let first = Task { try await loader.ready() }
        let second = Task { try await loader.ready() }
        first.cancel()
        let a = try await first.value
        let b = try await second.value
        let c = try await loader.ready()
        XCTAssertEqual([a,b,c],[7,7,7])
        XCTAssertEqual(calls,1)
        XCTAssertEqual(phases,[.preparing,.ready])
    }

    func testActualAssessmentCanRetryFailedPreparation() async throws {
        enum Failure: Error { case first }
        var calls = 0
        let loader = NativeSharedModelPreparation<Int> {
            calls += 1
            if calls == 1 { throw Failure.first }
            return 8
        }
        do {
            _ = try await loader.ready()
            XCTFail("First preparation should fail")
        } catch Failure.first {}
        XCTAssertEqual(loader.phase,.failed)
        let recovered = try await loader.ready()
        XCTAssertEqual(recovered,8)
        XCTAssertEqual(loader.phase,.ready)
        XCTAssertEqual(calls,2)
    }
}
