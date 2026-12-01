#if DEBUG
import XCTest
@testable import PathToPolish

final class NativeW23ShadowTimingTests: XCTestCase {
    func testBoundedTimingDoesNotCountFailedOrSkippedAsResults() {
        var summary = NativeW23ShadowTimings()
        XCTAssertNil(summary.p50)
        summary.recordFailure()
        summary.recordBusySkip()
        summary.record(milliseconds: -1)
        XCTAssertTrue(summary.values.isEmpty)
        for i in 1...50 { summary.record(milliseconds: i) }
        XCTAssertEqual(summary.values.count, 40)
        XCTAssertEqual(summary.values.first, 11)
        XCTAssertEqual(summary.p50, 30)
        XCTAssertEqual(summary.p95, 48)
        XCTAssertEqual(summary.failed, 1)
        XCTAssertEqual(summary.busySkipped, 1)
    }
}
#endif
