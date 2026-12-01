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
    func testViewportFitsAndClampsMapPanning() {
        let point = NativeExpeditionMap.Point(x:500,y:520)
        let fit = NativeExpeditionViewport(size:CGSize(width:350,height:430),
            mapWidth:1000,mapHeight:1041.7,zoom:1,pan:CGSize(width:5000,height:5000))
        XCTAssertEqual(fit.clampedPan(CGSize(width:1000,height:1000)),.zero)
        XCTAssertEqual(fit.point(point).x,175,accuracy:0.1)
        let zoomed = NativeExpeditionViewport(size:CGSize(width:350,height:430),
            mapWidth:1000,mapHeight:1041.7,zoom:3,pan:.zero)
        XCTAssertEqual(zoomed.scale,3*fit.scale,accuracy:0.0001)
        let limit = zoomed.clampedPan(CGSize(width:10000,height:-10000))
        XCTAssertGreaterThan(limit.width,0)
        XCTAssertLessThan(limit.height,0)
        XCTAssertLessThan(abs(limit.width),1000)
        XCTAssertEqual(zoomed.centered(on:point).width,0,accuracy:0.01)
    }

}
