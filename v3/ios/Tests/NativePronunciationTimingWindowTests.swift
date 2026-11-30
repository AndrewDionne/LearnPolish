import XCTest
@testable import PathToPolish

final class NativePronunciationTimingWindowTests: XCTestCase {
    func testWarmColdAndFailuresHaveSeparateDenominators() {
        var window = NativePronunciationTimingWindow()
        XCTAssertNil(window.summary(warm: true).scoredP50)
        window.record(warmAtStop: false, elapsed: 3.2, outcome: .scored)
        window.record(warmAtStop: false, elapsed: 5, outcome: .failed)
        for milliseconds in 1...20 {
            window.record(warmAtStop: true, elapsed: Double(milliseconds)/1000, outcome: .scored)
        }
        window.record(warmAtStop: true, elapsed: 9, outcome: .inconclusive)
        let warm = window.summary(warm: true)
        XCTAssertEqual(warm.attempts, 21)
        XCTAssertEqual(warm.scored, 20)
        XCTAssertEqual(warm.inconclusive, 1)
        XCTAssertEqual(warm.scoredP50, 10)
        XCTAssertEqual(warm.scoredP95, 19)
        let cold = window.summary(warm: false)
        XCTAssertEqual(cold.attempts, 2)
        XCTAssertEqual(cold.failed, 1)
        XCTAssertEqual(cold.scoredP50, 3200)
        XCTAssertEqual(cold.scoredP95, 3200)
    }

    func testBoundedWindowRejectsInvalidTimings() {
        var window = NativePronunciationTimingWindow()
        for value in [-1, Double.nan, Double.infinity, 3601] {
            window.record(warmAtStop: true, elapsed: value, outcome: .scored)
        }
        XCTAssertTrue(window.samples.isEmpty)
        for i in 1...45 {
            window.record(warmAtStop: true, elapsed: Double(i), outcome: .scored)
        }
        XCTAssertEqual(window.samples.count, 40)
        XCTAssertEqual(window.samples.first?.milliseconds, 6000)
        XCTAssertEqual(window.summary(warm: true).scoredP95, 43000)
        window = NativePronunciationTimingWindow()
        XCTAssertNil(window.summary(warm: true).scoredP95)
    }
}
