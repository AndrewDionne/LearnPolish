import XCTest
@testable import PathToPolish

@MainActor final class NativeExpeditionMapTests: XCTestCase {
    func testDestinationOrderUsesOriginalCurriculumCoverageNotXP() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let learner = LocalLearningStore(storageURL:dir.appendingPathComponent("learner.json"))
        let journey = try XCTUnwrap(learner.unifiedJourney)
        let map = try XCTUnwrap(NativeExpeditionMap.load(journey:journey))
        let initial = map.stops(journey:journey,coveredPrefix:0)
        XCTAssertEqual(initial.count,8)
        XCTAssertTrue(initial.allSatisfy { !$0.complete })
        XCTAssertEqual(initial.first?.destination.name,"Warszawa")
        let first = try XCTUnwrap(journey.chapters.first)
        let halfway = map.stops(journey:journey,coveredPrefix:first.nodes.count+1)
        XCTAssertTrue(halfway[0].complete)
        XCTAssertEqual(halfway[1].covered,1)
        XCTAssertFalse(halfway[1].complete)
        XCTAssertTrue(halfway.dropFirst(2).allSatisfy { $0.covered == 0 })
        XCTAssertTrue(map.stops(journey:journey,coveredPrefix:journey.nodes.count).allSatisfy(\.complete))
    }
}
