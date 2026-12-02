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
        XCTAssertEqual(initial.count,35)
        XCTAssertTrue(initial.allSatisfy { !$0.complete })
        XCTAssertEqual(initial.first?.destination.name,"Szydłowiec")
        XCTAssertEqual(initial.map(\.id),journey.nodes.map(\.id))
        XCTAssertEqual(initial.filter { $0.destination.milestone }.count,8)
        XCTAssertEqual(initial.filter { $0.destination.milestone }.map(\.destination.name),
            ["Radom","Kozienice","Płock","Ciechanów","Ostrołęka","Węgrów","Siedlce","Warszawa"])
        XCTAssertEqual(initial.last?.destination.name,"Warszawa")
        let halfway = map.stops(journey:journey,coveredPrefix:4)
        XCTAssertTrue(halfway.prefix(4).allSatisfy(\.complete))
        XCTAssertTrue(halfway.dropFirst(4).allSatisfy { !$0.complete })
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

    func testOptionalDetailRejectsInvalidSourceAndGeometry() throws {
        let line = [[20.0,20.0],[30.0,30.0]]
        let polygon = [[[20.0,20.0],[30.0,20.0],[30.0,30.0],[20.0,20.0]]]
        var fixture: [String:Any] = [
            "schemaVersion":1,"regionID":"mazowieckie","width":1000.0,"height":1041.7,
            "sourceURL":NativeExpeditionDetail.source,"sourceSHA256":String(repeating:"a",count:64),
            "attribution":NativeExpeditionDetail.credit,"license":NativeExpeditionDetail.licenceURL,
            "roads":["highway":[line],"primary":[line],"local":[line]],
            "forests":[polygon],"settlements":[polygon],"water":[polygon],"waterways":[line]
        ]
        func decode(_ value:[String:Any]) throws -> NativeExpeditionDetail? {
            NativeExpeditionDetail.decode(try JSONSerialization.data(withJSONObject:value),
                width:1000,height:1041.7)
        }
        XCTAssertNotNil(try decode(fixture))
        fixture["waterways"] = [[[20.0,20.0],[1001.0,20.0]]]
        XCTAssertNil(try decode(fixture))
        fixture["waterways"] = [line]
        fixture["sourceSHA256"] = "missing"
        XCTAssertNil(try decode(fixture))
    }

    func testStoreAndMapShareForwardCursorWithoutXP() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let learner = LocalLearningStore(storageURL:dir.appendingPathComponent("learner.json"))
        let map = try XCTUnwrap(learner.learningExpeditionMap)
        XCTAssertEqual(learner.expeditionStops.count,35)
        XCTAssertEqual(learner.expeditionStops.filter(\.complete).count,0)
        XCTAssertEqual(learner.expeditionStops.reduce(0) { $0 + $1.covered },learner.adaptiveJourneyCoveredCount)
        XCTAssertEqual(learner.expedition.totalXP,0)
        XCTAssertEqual(learner.expeditionStops.map(\.id),map.destinations.map(\.nodeID))
    }

    func testLocalViewportKeepsCurrentAndNextWithinVisibleWindow() {
        let points = [NativeExpeditionMap.Point(x:480,y:900),NativeExpeditionMap.Point(x:540,y:850)]
        let view = NativeExpeditionViewport.local(size:CGSize(width:350,height:320),
            mapWidth:1000,mapHeight:1041.7,points:points)
        XCTAssertGreaterThan(view.zoom,1)
        XCTAssertLessThanOrEqual(view.zoom,NativeExpeditionViewport.maximumZoom)
        XCTAssertGreaterThan(view.zoom,4)
        for point in points {
            let p = view.point(point)
            XCTAssertTrue((0...350).contains(p.x))
            XCTAssertTrue((0...320).contains(p.y))
        }
    }

    func testOptionalBranchesCannotUseUnreachedAnchorsOrFutureItems() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let learner = LocalLearningStore(storageURL:dir.appendingPathComponent("learner.json"))
        let map = try XCTUnwrap(learner.learningExpeditionMap)
        let journey = try XCTUnwrap(learner.unifiedJourney)
        XCTAssertEqual(map.branches.count,8)
        let branch = try XCTUnwrap(map.branches.first)
        let anchor = try XCTUnwrap(journey.nodes.firstIndex { $0.id == branch.anchorNodeID })
        let ids = Set(journey.nodes.flatMap(\.sourceIDs))
        let blocked = NativeExpeditionReviewPlan.cards(stops:map.stops(journey:journey,coveredPrefix:anchor),
            anchorID:branch.anchorNodeID,kinds:[.reading,.listening],lessons:learner.lessons,
            records:[:],events:[],explicitIntroductions:ids)
        XCTAssertTrue(blocked.isEmpty)
        let allowed = Set(journey.nodes.prefix(anchor+1).flatMap(\.sourceIDs))
        let available = NativeExpeditionReviewPlan.cards(stops:map.stops(journey:journey,coveredPrefix:anchor+1),
            anchorID:branch.anchorNodeID,kinds:[.reading,.listening,.vocabulary,.writtenRecall],
            lessons:learner.lessons,records:[:],events:[],explicitIntroductions:ids)
        XCTAssertFalse(available.isEmpty)
        XCTAssertLessThanOrEqual(available.count,6)
        XCTAssertTrue(available.allSatisfy { allowed.contains($0.id) })
        XCTAssertEqual(Set(available.map(\.id)).count,available.count)
        XCTAssertEqual(learner.expeditionStops.filter(\.complete).count,0)
    }

    func testRegionalCompletionRequiresEntireNonemptyJourney() {
        XCTAssertEqual(NativeExpeditionJourneyStatus(total:0,covered:0),.unavailable)
        XCTAssertEqual(NativeExpeditionJourneyStatus(total:35,covered:34),.travelling)
        XCTAssertEqual(NativeExpeditionJourneyStatus(total:35,covered:35),.completed)
    }

    func testReviewedAtlasFootprintsRequireExactNamesAndDisjointPolygonIndices() throws {
        let names = Set((0..<41).map { "town-\($0)" }+["Warszawa","Łochów"])
        var towns = Dictionary(uniqueKeysWithValues:names.map { ($0,[Int]()) })
        towns["Warszawa"] = Array(0..<166)
        towns["town-0"] = Array(166..<452)
        func decode(_ groups:[String:[Int]], digest:String=NativeExpeditionFootprints.detailSHA) throws -> NativeExpeditionFootprints? {
            let raw = try JSONSerialization.data(withJSONObject:[
                "schemaVersion":1,"detailSHA256":digest,"towns":groups
            ])
            return NativeExpeditionFootprints.decode(raw,names:names,polygonCount:3687)
        }
        XCTAssertNotNil(try decode(towns))
        XCTAssertNil(try decode(towns,digest:"wrong"))
        towns["town-0"] = [0]+Array(167..<452)
        XCTAssertNil(try decode(towns))
        towns["town-0"] = [3687]+Array(167..<452)
        XCTAssertNil(try decode(towns))
    }

    func testBundledReviewedAtlas() throws {
        // The accepted atlas candidate must ship the real reviewed asset.
        let bundle = Bundle.main
        XCTAssertNotNil(bundle.url(forResource:"mazowieckie-detail",withExtension:"json",subdirectory:"generated"))
        let detail = try XCTUnwrap(NativeExpeditionDetail.load(width:1000,height:1041.7,bundle:bundle))
        XCTAssertEqual(detail.settlements.count,3687)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let learner = LocalLearningStore(storageURL:dir.appendingPathComponent("learner.json"))
        let map = try XCTUnwrap(learner.learningExpeditionMap)
        let names = Set(map.destinations.map(\.name)+map.branches.map(\.name))
        let groups = try XCTUnwrap(NativeExpeditionFootprints.load(names:names,polygonCount:detail.settlements.count,bundle:bundle))
        let paths = NativeExpeditionDetailPaths(detail,grouping:groups)
        XCTAssertEqual(paths.footprints.count,42)
        XCTAssertNotNil(paths.footprints["Warszawa"])
        XCTAssertNil(paths.footprints["Łochów"])
    }

    func testAuthoredRouteLegsPreserveAllStopsAndMilestones() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let learner = LocalLearningStore(storageURL:dir.appendingPathComponent("learner.json"))
        let map = try XCTUnwrap(learner.learningExpeditionMap)
        let journey = try XCTUnwrap(learner.unifiedJourney)
        XCTAssertTrue(NativeExpeditionRoutePlan.legs(stops:[]).isEmpty)
        for prefix in 0...35 {
            let stops = map.stops(journey:journey,coveredPrefix:prefix)
            let legs = NativeExpeditionRoutePlan.legs(stops:stops)
            XCTAssertEqual(legs.count,8)
            XCTAssertEqual(legs.map(\.number),Array(1...8))
            XCTAssertEqual(legs.map(\.id),Array(1...8))
            XCTAssertEqual(legs.flatMap(\.stops).map(\.id),journey.nodes.map(\.id))
            XCTAssertEqual(legs.map { $0.stops.count },[3,5,8,4,4,4,3,4])
            XCTAssertEqual(legs.compactMap { $0.milestone?.destination.name },
                ["Radom","Kozienice","Płock","Ciechanów","Ostrołęka","Węgrów","Siedlce","Warszawa"])
            XCTAssertEqual(legs.reduce(0) { $0 + $1.covered },prefix)
            XCTAssertEqual(legs.first(where: { !$0.complete })?.stops.first(where: { !$0.complete })?.id,
                stops.first(where: { !$0.complete })?.id)
            XCTAssertEqual(legs.allSatisfy(\.complete),prefix == 35)
        }
        let review = NativeExpeditionRoutePlan.legs(stops:map.stops(journey:journey,coveredPrefix:34))
        XCTAssertEqual(review[7].covered,3)
        XCTAssertEqual(review[7].milestone?.destination.name,"Warszawa")
        XCTAssertFalse(review[7].complete)
        XCTAssertEqual(learner.expedition.totalXP,0)
    }

    func testReachedMilestoneRemainsAvailableAcrossEveryJourneyPrefix() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let learner = LocalLearningStore(storageURL:dir.appendingPathComponent("learner.json"))
        let map = try XCTUnwrap(learner.learningExpeditionMap)
        let journey = try XCTUnwrap(learner.unifiedJourney)
        for prefix in 0...35 {
            let stops = map.stops(journey:journey,coveredPrefix:prefix)
            let reached = stops.filter { $0.complete && $0.destination.milestone }
            XCTAssertEqual(NativeExpeditionReviewPlan.milestone(stops:stops,selectedID:nil)?.id,reached.last?.id)
            XCTAssertEqual(NativeExpeditionReviewPlan.milestone(stops:stops,
                selectedID:stops.first { !$0.complete }?.id)?.id,reached.last?.id)
            if let first = reached.first {
                XCTAssertEqual(NativeExpeditionReviewPlan.milestone(stops:stops,selectedID:first.id)?.id,first.id)
            }
        }
        let stops = map.stops(journey:journey,coveredPrefix:34)
        XCTAssertEqual(NativeExpeditionReviewPlan.milestone(stops:stops,selectedID:nil)?.destination.name,"Siedlce")
        XCTAssertEqual(NativeExpeditionReviewPlan.milestone(stops:map.stops(journey:journey,coveredPrefix:35),selectedID:nil)?.destination.name,"Warszawa")
        XCTAssertEqual(NativeExpeditionReviewPlan.milestoneKinds(chapterID:"polish-sounds").first,.pronunciation)
        XCTAssertEqual(NativeExpeditionReviewPlan.milestoneKinds(chapterID:"first-sentences").first,.writtenRecall)
        XCTAssertEqual(NativeExpeditionReviewPlan.milestoneKinds(chapterID:"real-conversations").first,.listening)
        for chapter in journey.chapters {
            let kinds = NativeExpeditionReviewPlan.milestoneKinds(chapterID:chapter.id)
            XCTAssertEqual(Set(kinds.map(\.rawValue)).count,kinds.count)
            XCTAssertLessThanOrEqual(kinds.count,6)
        }
    }

    func testOptionalSideTripAvailabilityAndNearbyRankingAcrossJourney() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let learner = LocalLearningStore(storageURL:dir.appendingPathComponent("learner.json"))
        let map = try XCTUnwrap(learner.learningExpeditionMap)
        let journey = try XCTUnwrap(learner.unifiedJourney)
        let ids = journey.nodes.map(\.id)
        for prefix in 0...ids.count {
            let stops = map.stops(journey:journey,coveredPrefix:prefix)
            let available = NativeExpeditionReviewPlan.availableBranches(map.branches,stops:stops)
            let nearby = NativeExpeditionReviewPlan.nearbyBranches(map.branches,stops:stops)
            let expected = map.branches.filter { ids.prefix(prefix).contains($0.anchorNodeID) }
            XCTAssertEqual(available.map(\.id),expected.map(\.id))
            XCTAssertEqual(Set(nearby.map(\.id)),Set(expected.filter {
                guard let anchor = ids.firstIndex(of:$0.anchorNodeID) else { return false }
                return prefix-anchor <= 4
            }.map(\.id)))
            let indices = nearby.compactMap { ids.firstIndex(of:$0.anchorNodeID) }
            XCTAssertEqual(indices,indices.sorted(by:>))
        }
        XCTAssertEqual(NativeExpeditionReviewPlan.availableBranches(map.branches,
            stops:map.stops(journey:journey,coveredPrefix:35)).count,8)
        XCTAssertEqual(learner.adaptiveJourneyCoveredCount,0)
        XCTAssertEqual(learner.expedition.totalXP,0)
    }

    func testWarsawFinalCorridorsAndSourceSafeCapstone() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let learner = LocalLearningStore(storageURL:dir.appendingPathComponent("learner.json"))
        let map = try XCTUnwrap(learner.learningExpeditionMap)
        let journey = try XCTUnwrap(learner.unifiedJourney)
        XCTAssertTrue(map.validCorridors())
        XCTAssertEqual(map.corridors.main.count,34)
        XCTAssertEqual(map.corridors.branches.count,8)
        XCTAssertTrue((map.corridors.main+map.corridors.branches).allSatisfy {
            $0.kind == "road-derived" && $0.points.count > 2
        })
        XCTAssertEqual(map.corridors.main.last?.from,"Pruszków")
        XCTAssertEqual(map.corridors.main.last?.to,"Warszawa")
        XCTAssertEqual(map.destinations.map(\.nodeID),journey.nodes.map(\.id))
        let expectedAnchors = ["Radom","Pionki","Grójec","Pruszków","Błonie","Maków Mazowiecki","Łochów","Mordy"]
        XCTAssertEqual(map.branches.compactMap { branch in
            map.destinations.first { $0.id == branch.anchorNodeID }?.name
        },expectedAnchors)
        let ids = Set(journey.nodes.flatMap(\.sourceIDs))
        let last = try XCTUnwrap(journey.nodes.last?.id)
        let kinds = NativeExpeditionReviewPlan.milestoneKinds(chapterID:"real-conversations")
        let blocked = NativeExpeditionReviewPlan.cards(stops:map.stops(journey:journey,coveredPrefix:34),
            anchorID:last,kinds:kinds,lessons:learner.lessons,records:[:],events:[],
            explicitIntroductions:ids,limit:16,cumulative:true)
        XCTAssertTrue(blocked.isEmpty)
        let reached = map.stops(journey:journey,coveredPrefix:35)
        let cards = NativeExpeditionReviewPlan.cards(stops:reached,
            anchorID:last,kinds:kinds,lessons:learner.lessons,records:[:],events:[],
            explicitIntroductions:ids,limit:16,cumulative:true)
        XCTAssertFalse(cards.isEmpty)
        XCTAssertLessThanOrEqual(cards.count,16)
        XCTAssertEqual(Set(cards.map(\.id)).count,cards.count)
        XCTAssertTrue(cards.allSatisfy { ids.contains($0.id) })
        let unintroduced = NativeExpeditionReviewPlan.cards(stops:reached,
            anchorID:last,kinds:kinds,lessons:learner.lessons,records:[:],events:[],
            explicitIntroductions:[],limit:16,cumulative:true)
        XCTAssertTrue(unintroduced.isEmpty)
        XCTAssertEqual(learner.adaptiveJourneyCoveredCount,0)
        XCTAssertEqual(learner.expedition.totalXP,0)
    }

    func testGameMapStatsFollowAll36CoveragePrefixesNotXP() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let learner = LocalLearningStore(storageURL:dir.appendingPathComponent("learner.json"))
        let map = try XCTUnwrap(learner.learningExpeditionMap)
        let journey = try XCTUnwrap(learner.unifiedJourney)
        for prefix in 0...35 {
            let stops = map.stops(journey:journey,coveredPrefix:prefix)
            let stats = NativeExpeditionStatistics(stops:stops,branches:map.branches,xp:900)
            XCTAssertEqual(stats.visited,prefix)
            XCTAssertEqual(stats.destinations,35)
            XCTAssertEqual(stats.milestones,[3,8,16,20,24,28,31,35].filter { $0 <= prefix }.count)
            XCTAssertEqual(stats.milestoneTotal,8)
            XCTAssertEqual(stats.sideTripTotal,8)
            XCTAssertEqual(stats.unlockedSideTrips,map.branches.filter { journey.nodes.prefix(prefix).map(\.id).contains($0.anchorNodeID) }.count)
            XCTAssertEqual(stats.completedJourneys,prefix == 35 ? 1 : 0)
            XCTAssertEqual(stats.authoredJourneys,1)
            XCTAssertEqual(stats.xp,900)
        }
        let missing = NativeExpeditionStatistics(stops:[],branches:[],xp:900)
        XCTAssertEqual(missing.completedJourneys,0)
        XCTAssertEqual(missing.authoredJourneys,0)
    }

    func testGameMapMarkerHierarchyAndLabelPlacement() {
        let smaller = NativeExpeditionMapPresentation.markerRadius(name:"Small town",milestone:false,footprintArea:1)
        let large = NativeExpeditionMapPresentation.markerRadius(name:"Large town",milestone:true,footprintArea:400)
        let warsaw = NativeExpeditionMapPresentation.markerRadius(name:"Warszawa",milestone:true,footprintArea:nil)
        XCTAssertLessThan(smaller,large)
        XCTAssertLessThan(large,warsaw)
        let candidates:[NativeExpeditionMapPresentation.LabelCandidate] = [
            .init(id:"next",name:"Warszawa",point:CGPoint(x:160,y:170),priority:5),
            .init(id:"small",name:"Pruszków",point:CGPoint(x:169,y:175),priority:1),
            .init(id:"north",name:"Płock",point:CGPoint(x:90,y:95),priority:2)
        ]
        let size = CGSize(width:350,height:360)
        let labels = NativeExpeditionMapPresentation.labels(candidates,size:size)
        XCTAssertEqual(labels.first?.id,"next")
        XCTAssertEqual(Set(labels.map(\.id)).count,labels.count)
        XCTAssertTrue(labels.allSatisfy { CGRect(origin:.zero,size:size).contains($0.center) })
        XCTAssertTrue(labels.contains { $0.id == "north" })
    }

    func testTighterLocalCameraKeepsEveryAdjacentPairOnScreen() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let learner = LocalLearningStore(storageURL:dir.appendingPathComponent("learner.json"))
        let map = try XCTUnwrap(learner.learningExpeditionMap)
        let size = CGSize(width:350,height:360)
        for prefix in 0...35 {
            let points = [prefix > 0 ? map.destinations[prefix-1].point : nil,
                          prefix < 35 ? map.destinations[prefix].point : nil].compactMap { $0 }
            let viewport = NativeExpeditionViewport.local(size:size,mapWidth:CGFloat(map.width),
                mapHeight:CGFloat(map.height),points:points)
            for point in points {
                XCTAssertTrue(CGRect(origin:.zero,size:size).contains(viewport.point(point)))
            }
        }
    }

    func testAllAuthoredTravelStatesFollowCoverageAndBranchEligibility() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let learner = LocalLearningStore(storageURL:dir.appendingPathComponent("learner.json"))
        let map = try XCTUnwrap(learner.learningExpeditionMap)
        let journey = try XCTUnwrap(learner.unifiedJourney)
        for prefix in 0...35 {
            let stops = map.stops(journey:journey,coveredPrefix:prefix)
            let next = stops.first { !$0.complete }
            let main = stops.map {
                NativeExpeditionTravelState.main(covered:$0.complete,isNext:$0.id == next?.id)
            }
            XCTAssertEqual(main.filter { $0 == .covered }.count,prefix)
            XCTAssertEqual(main.filter { $0 == .active }.count,prefix < 35 ? 1 : 0)
            XCTAssertEqual(main.filter { $0 == .locked }.count,max(0,34-prefix))
            let open = NativeExpeditionReviewPlan.availableBranches(map.branches,stops:stops)
            let side = map.branches.map { branch in
                NativeExpeditionTravelState.sideTrip(unlocked:open.contains { $0.id == branch.id })
            }
            XCTAssertEqual(side.filter { $0 == .active }.count,open.count)
            XCTAssertEqual(side.filter { $0 == .locked }.count,8-open.count)
            XCTAssertFalse(side.contains(.covered))
        }
    }

    func testBoldRoutesAndMarkerScaleKeepTravelHierarchy() {
        for overview in [false,true] {
            let covered = NativeExpeditionTravelState.covered
            let active = NativeExpeditionTravelState.active
            let locked = NativeExpeditionTravelState.locked
            XCTAssertGreaterThan(active.routeWidth(overview:overview),covered.routeWidth(overview:overview))
            XCTAssertGreaterThan(covered.routeWidth(overview:overview),locked.routeWidth(overview:overview))
            XCTAssertGreaterThan(locked.routeWidth(overview:overview),1.2)
            XCTAssertTrue(covered.routeDash(overview:overview).isEmpty)
            XCTAssertFalse(covered.routeDash(overview:overview,schematic:true).isEmpty)
            XCTAssertFalse(active.routeDash(overview:overview).isEmpty)
            XCTAssertFalse(locked.routeDash(overview:overview).isEmpty)
            XCTAssertGreaterThan(locked.routeWidth(overview:overview,optional:true),1.0)
            let small = NativeExpeditionMapPresentation.markerRadius(name:"Town",milestone:false,footprintArea:1,overview:overview)
            let large = NativeExpeditionMapPresentation.markerRadius(name:"City",milestone:true,footprintArea:400,overview:overview)
            let warsaw = NativeExpeditionMapPresentation.markerRadius(name:"Warszawa",milestone:true,footprintArea:400,overview:overview)
            XCTAssertGreaterThan(small,3.2)
            XCTAssertLessThan(small,large)
            XCTAssertLessThan(large,warsaw)
            XCTAssertLessThanOrEqual(warsaw,13)
        }
    }

    func testLabelsReserveAmplifiedMarkers() {
        let candidates:[NativeExpeditionMapPresentation.LabelCandidate] = [
            .init(id:"capital",name:"Warszawa",point:CGPoint(x:160,y:170),priority:5,radius:13),
            .init(id:"town",name:"Pruszków",point:CGPoint(x:190,y:184),priority:1,radius:8),
            .init(id:"other",name:"Płock",point:CGPoint(x:82,y:88),priority:2,radius:11)
        ]
        let size = CGSize(width:350,height:360)
        let placed = NativeExpeditionMapPresentation.labels(candidates,size:size)
        XCTAssertEqual(placed.first?.id,"capital")
        for label in placed {
            guard let source = candidates.first(where:{ $0.id == label.id }) else {
                XCTFail("Unknown label"); continue
            }
            let width = min(max(38,CGFloat(source.name.count)*6.4+8),max(38,size.width-8))
            let rect = CGRect(x:label.center.x-width/2,y:label.center.y-8.5,width:width,height:17)
            for candidate in candidates {
                let r = candidate.radius+2
                XCTAssertFalse(rect.intersects(CGRect(x:candidate.point.x-r,y:candidate.point.y-r,width:2*r,height:2*r)))
            }
        }
    }

}
