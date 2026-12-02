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
    func testPairedSequentialTimingAndDraftCoverageAreNotScores() {
        var summary = NativeW23ShadowTimings()
        summary.record(milliseconds:100,draftAvailable:true,
                       recognitionMilliseconds:200,sequentialMilliseconds:320)
        summary.record(milliseconds:150,draftAvailable:false,
                       recognitionMilliseconds:300,sequentialMilliseconds:470)
        summary.record(milliseconds:80,recognitionMilliseconds:500,sequentialMilliseconds:100)
        summary.recordFailure()
        XCTAssertEqual(summary.completed,3)
        XCTAssertEqual(summary.draftAvailable,1)
        XCTAssertEqual(summary.recognitionStopToResult,[200,300])
        XCTAssertEqual(summary.sequentialStopToResult,[320,470])
        XCTAssertEqual(summary.sequentialP95,470)
        XCTAssertEqual(summary.failed,1)
    }

}
#endif
