import Foundation
import SwiftUI

/// Offline cartographic prototype. Curriculum coverage, not XP or an
/// estimated pronunciation score, determines arrival.
struct NativeExpeditionMap: Decodable {
    struct Point: Decodable { let x: Double; let y: Double }
    struct Destination: Decodable, Identifiable {
        let nodeID: String
        let chapterID: String
        let milestone: Bool
        let name: String
        let longitude: Double
        let latitude: Double
        let point: Point
        let labelX: Int
        let labelY: Int
        var id: String { nodeID }
    }
    struct Branch: Decodable, Identifiable {
        let id: String
        let name: String
        let longitude: Double
        let latitude: Double
        let point: Point
        let anchorNodeID: String
        let kind: NativeFocusedAssessmentKind
        enum CodingKeys: String,CodingKey { case id,name,longitude,latitude,point,anchorNodeID,kind }
        init(from decoder:Decoder) throws {
            let c = try decoder.container(keyedBy:CodingKeys.self)
            id = try c.decode(String.self,forKey:.id)
            name = try c.decode(String.self,forKey:.name)
            longitude = try c.decode(Double.self,forKey:.longitude)
            latitude = try c.decode(Double.self,forKey:.latitude)
            point = try c.decode(Point.self,forKey:.point)
            anchorNodeID = try c.decode(String.self,forKey:.anchorNodeID)
            let raw = try c.decode(String.self,forKey:.kind)
            guard let skill = NativeFocusedAssessmentKind(rawValue:raw) else {
                throw DecodingError.dataCorruptedError(forKey:.kind,in:c,debugDescription:"Unknown branch skill")
            }
            kind = skill
        }
    }
    struct Corridor: Decodable {
        let from: String
        let to: String
        let kind: String
        let points: [[Double]]
        func valid(from name:String, start:Point, to endName:String, end:Point,
                   width:Double, height:Double) -> Bool {
            from == name && to == endName &&
            (kind == "road-derived" || kind == "schematic") &&
            (2...1000).contains(points.count) &&
            points.first == [start.x,start.y] && points.last == [end.x,end.y] &&
            points.allSatisfy { p in
                p.count == 2 && p[0].isFinite && p[1].isFinite &&
                (0...width).contains(p[0]) && (0...height+0.1).contains(p[1])
            }
        }
        var vertices: [Point] { points.compactMap { p in
            guard p.count == 2 else { return nil }
            return Point(x:p[0],y:p[1])
        } }
    }
    struct Corridors: Decodable {
        let schemaVersion: Int
        let main: [Corridor]
        let branches: [Corridor]
    }
    let corridors: Corridors
    let branches: [Branch]
    let schemaVersion: Int
    let regionID: String
    let name: String
    let width: Double
    let height: Double
    let rings: [[Point]]
    let destinations: [Destination]

    static func load(journey: NativeUnifiedJourney, bundle: Bundle = .main) -> Self? {
        guard let url = bundle.url(forResource: "mazowieckie-map", withExtension: "json",
                                   subdirectory: "generated"),
              let data = try? Data(contentsOf: url), data.count < 250_000,
              let map = try? JSONDecoder().decode(Self.self, from: data),
              map.schemaVersion == 3, map.regionID == "mazowieckie",
              map.width.isFinite, map.height.isFinite, map.width > 0, map.height > 0,
              map.destinations.map(\.nodeID) == journey.nodes.map(\.id),
              map.destinations.map(\.chapterID) == journey.chapters.flatMap({ chapter in chapter.nodes.map { _ in chapter.id } }),
              map.destinations.filter(\.milestone).map(\.name) ==
                  ["Radom","Kozienice","Płock","Ciechanów","Ostrołęka","Węgrów","Siedlce","Warszawa"],
              map.destinations.enumerated().compactMap({ $0.element.milestone ? $0.offset+1 : nil }) == [3,8,16,20,24,28,31,35],
              map.destinations.last?.name == "Warszawa",
              Set(map.destinations.map(\.name)).count == journey.nodes.count,
              map.branches.count <= 16,
              Set(map.branches.map(\.id)).count == map.branches.count,
              Set(map.destinations.map(\.name)+map.branches.map(\.name)).count == map.destinations.count+map.branches.count,
              map.branches.allSatisfy({ branch in
                  !branch.name.isEmpty && map.destinations.contains { $0.nodeID == branch.anchorNodeID }
              }),
              map.validCorridors(),
              !map.rings.isEmpty, map.rings.allSatisfy({ $0.count >= 4 && $0.count <= 10_000 }),
              (map.rings.flatMap { $0 } + map.destinations.map(\.point) + map.branches.map(\.point)).allSatisfy({
                  $0.x.isFinite && $0.y.isFinite &&
                  (0...map.width).contains($0.x) && (0...map.height+0.1).contains($0.y)
              }) else { return nil }
        return map
    }

    func validCorridors() -> Bool {
        guard corridors.schemaVersion == 1, destinations.count >= 2,
              corridors.main.count == destinations.count-1,
              corridors.branches.count == branches.count else { return false }
        for i in corridors.main.indices {
            let a = destinations[i], b = destinations[i+1]
            guard corridors.main[i].valid(from:a.name,start:a.point,to:b.name,end:b.point,
                width:width,height:height) else { return false }
        }
        for i in branches.indices {
            let b = branches[i]
            guard let a = destinations.first(where:{ $0.id == b.anchorNodeID }),
                  corridors.branches[i].valid(from:a.name,start:a.point,to:b.name,end:b.point,
                    width:width,height:height) else { return false }
        }
        return true
    }

    struct Stop: Identifiable {
        let destination: Destination
        let node: NativeUnifiedJourneyNode
        let chapter: NativeUnifiedJourneyChapter
        let covered: Int
        var id: String { destination.id }
        var complete: Bool { covered == 1 }
    }

    /// The forward prefix is authoritative. Optional later visits do not
    /// teleport the learner or artificially mark intermediate towns visited.
    func stops(journey: NativeUnifiedJourney, coveredPrefix: Int) -> [Stop] {
        let chapters = journey.chapters.flatMap { chapter in chapter.nodes.map { _ in chapter } }
        return zip(destinations,journey.nodes).enumerated().map { index,pair in
            Stop(destination:pair.0,node:pair.1,chapter:chapters[index],
                covered:index < max(0,coveredPrefix) ? 1 : 0)
        }
    }
}

/// The same source-ordered itinerary, grouped into geographical travel legs.
/// This is a read-only projection of the existing forward cursor, not a
/// second route, a new achievement ledger, or a score gate.
enum NativeExpeditionRoutePlan {
    struct Leg: Identifiable {
        let number: Int
        let stops: [NativeExpeditionMap.Stop]
        var id: Int { number }
        var title: String { milestone?.destination.name ?? "Route" }
        var covered: Int { stops.filter(\.complete).count }
        var complete: Bool { !stops.isEmpty && covered == stops.count }
        var milestone: NativeExpeditionMap.Stop? { stops.last(where: { $0.destination.milestone }) }
    }

    static func legs(stops:[NativeExpeditionMap.Stop]) -> [Leg] {
        var groups: [[NativeExpeditionMap.Stop]] = []
        for stop in stops {
            if let last = groups.indices.last, groups[last].last?.destination.milestone == false {
                groups[last].append(stop)
            } else {
                groups.append([stop])
            }
        }
        return groups.enumerated().compactMap { index, group in
            guard !group.isEmpty else { return nil }
            return Leg(number:index+1,stops:group)
        }
    }
}

/// Keep the geographic transform and its pan limits independent of game
/// progression. Marker hit targets stay constant screen size.
struct NativeExpeditionViewport {
    let size: CGSize
    let mapWidth: CGFloat
    let mapHeight: CGFloat
    let zoom: CGFloat
    let pan: CGSize
    private let padding: CGFloat = 38

    var fitScale: CGFloat {
        min(max(1,size.width-2*padding)/mapWidth,max(1,size.height-2*padding)/mapHeight)
    }
    static let maximumZoom: CGFloat = 7
    var scale: CGFloat { fitScale * min(Self.maximumZoom,max(1,zoom)) }
    func clampedPan(_ proposed:CGSize) -> CGSize {
        let horizontal = max(0,(mapWidth*scale-max(1,size.width-2*padding))/2)
        let vertical = max(0,(mapHeight*scale-max(1,size.height-2*padding))/2)
        return CGSize(width:min(horizontal,max(-horizontal,proposed.width)),
                      height:min(vertical,max(-vertical,proposed.height)))
    }
    var origin: CGPoint {
        let offset = clampedPan(pan)
        return CGPoint(x:(size.width-mapWidth*scale)/2+offset.width,
                       y:(size.height-mapHeight*scale)/2+offset.height)
    }
    func point(_ p:NativeExpeditionMap.Point) -> CGPoint {
        CGPoint(x:origin.x+CGFloat(p.x)*scale,y:origin.y+CGFloat(p.y)*scale)
    }
    func centered(on p:NativeExpeditionMap.Point) -> CGSize {
        clampedPan(CGSize(width:(mapWidth/2-CGFloat(p.x))*scale,
                          height:(mapHeight/2-CGFloat(p.y))*scale))
    }
}


/// Screen-space symbols are deliberately schematic, sized by learning
/// significance and genuine mapped footprint area, not population estimates.
/// One travel-state vocabulary for routes, real settlement footprints,
/// symbols and labels. Optional travel can be open but is not recorded
/// as completed in the current data model.
enum NativeExpeditionTravelState: Int, CaseIterable {
    case locked, covered, active

    static func main(covered:Bool,isNext:Bool) -> Self {
        covered ? .covered : isNext ? .active : .locked
    }
    static func sideTrip(unlocked:Bool) -> Self {
        unlocked ? .active : .locked
    }
    var ink:Color {
        switch self {
        case .covered: return NativeExpeditionInk.completed
        case .active: return NativeExpeditionInk.next
        case .locked: return NativeExpeditionInk.ahead
        }
    }
    func routeWidth(overview:Bool,optional:Bool=false) -> CGFloat {
        let width:CGFloat
        switch self {
        case .locked: width = overview ? 1.8 : 3.2
        case .covered: width = overview ? 2.5 : 4.0
        case .active: width = overview ? 2.8 : 4.5
        }
        return optional ? width*0.8 : width
    }
    func routeDash(overview:Bool,schematic:Bool=false) -> [CGFloat] {
        if self == .covered && !schematic { return [] }
        return overview ? [4,3] : [7,5]
    }
}

enum NativeExpeditionMapPresentation {
    static func markerRadius(name:String,milestone:Bool,footprintArea:CGFloat?,overview:Bool=false) -> CGFloat {
        if name == "Warszawa" { return overview ? 7.5 : 13 }
        let base:CGFloat = milestone ? 8.5 : 6
        let area = max(0,footprintArea ?? 0)
        let radius = min(milestone ? 11.5 : 8,max(base,CGFloat(sqrt(Double(area)))*0.48))
        return overview ? radius*0.60 : radius
    }
    static func sideTripRadius(overview:Bool) -> CGFloat { overview ? 3.5 : 5.5 }

    struct LabelCandidate {
        let id:String
        let name:String
        let point:CGPoint
        let priority:Int
        var radius:CGFloat = 8
    }
    struct PlacedLabel: Identifiable {
        let id:String
        let name:String
        let center:CGPoint
        let priority:Int
    }

    /// Deterministic collision-aware placement. Reserve the top-right map
    /// control and every visible destination marker. Lower-priority labels
    /// may be omitted at overview scale; every town stays selectable/listed.
    static func labels(_ candidates:[LabelCandidate],size:CGSize) -> [PlacedLabel] {
        let bounds = CGRect(x:3,y:3,width:max(0,size.width-6),height:max(0,size.height-6))
        var occupied = candidates.map {
            let r = $0.radius+2
            return CGRect(x:$0.point.x-r,y:$0.point.y-r,width:2*r,height:2*r)
        }
        occupied.append(CGRect(x:max(0,size.width-135),y:0,width:135,height:44))
        var result:[PlacedLabel] = []
        for candidate in candidates.sorted(by:{
            $0.priority == $1.priority ? $0.id < $1.id : $0.priority > $1.priority
        }) {
            let width = min(max(38,CGFloat(candidate.name.count)*6.4+8),max(38,size.width-8))
            let height:CGFloat = 17
            let r = candidate.radius
            let vertical = r+height/2+6
            let horizontal = r+width/2+6
            let offsets:[CGPoint] = [
                CGPoint(x:0,y:-vertical),CGPoint(x:0,y:vertical),
                CGPoint(x:horizontal,y:0),CGPoint(x:-horizontal,y:0),
                CGPoint(x:horizontal,y:-vertical),CGPoint(x:-horizontal,y:vertical)
            ]
            for offset in offsets {
                let center = CGPoint(x:candidate.point.x+offset.x,y:candidate.point.y+offset.y)
                let rect = CGRect(x:center.x-width/2,y:center.y-height/2,width:width,height:height)
                guard bounds.contains(rect), !occupied.contains(where:{ $0.intersects(rect) }) else { continue }
                occupied.append(rect)
                result.append(.init(id:candidate.id,name:candidate.name,center:center,priority:candidate.priority))
                break
            }
        }
        return result
    }
}

enum NativeExpeditionInk {
    static let completed = Color(red:0.13,green:0.36,blue:0.66)
    static let next = Color(red:0.965,green:0.733,blue:0.196)
    static let ahead = Color(red:0.62,green:0.63,blue:0.64)
}

extension NativeExpeditionViewport {
    /// Fit current and next in a local window, not a fictional GPS position.
    static func local(size:CGSize,mapWidth:CGFloat,mapHeight:CGFloat,
                      points:[NativeExpeditionMap.Point]) -> Self {
        let fit = Self(size:size,mapWidth:mapWidth,mapHeight:mapHeight,zoom:1,pan:.zero)
        guard let first = points.first else { return fit }
        let xs = points.map(\.x), ys = points.map(\.y)
        let dx = max(1,(xs.max() ?? first.x)-(xs.min() ?? first.x))
        let dy = max(1,(ys.max() ?? first.y)-(ys.min() ?? first.y))
        let desired = min(max(1,size.width-80)/CGFloat(dx),max(1,size.height-80)/CGFloat(dy))
        let zoom = min(Self.maximumZoom,max(1,desired/fit.fitScale))
        let focus = NativeExpeditionMap.Point(x:((xs.min() ?? first.x)+(xs.max() ?? first.x))/2,
            y:((ys.min() ?? first.y)+(ys.max() ?? first.y))/2)
        let expanded = Self(size:size,mapWidth:mapWidth,mapHeight:mapHeight,zoom:zoom,pan:.zero)
        return Self(size:size,mapWidth:mapWidth,mapHeight:mapHeight,zoom:zoom,
                    pan:expanded.centered(on:focus))
    }
}

/// Optional branch and milestone review: source-ordered covered prefix only.
/// No new answers, no mastery claim, no extra progression receipt.
enum NativeExpeditionReviewPlan {
    /// Keep the latest reached milestone available after the next small town
    /// is covered. An explicitly selected reached milestone takes precedence.
    static func milestone(stops:[NativeExpeditionMap.Stop], selectedID:String?) -> NativeExpeditionMap.Stop? {
        let reached = stops.filter { $0.complete && $0.destination.milestone }
        return reached.first { $0.id == selectedID } ?? reached.last
    }

    /// Chapter-specific emphasis, not new assessment content. The queue
    /// still refuses unknown, ambiguous or unavailable source material.
    static func availableBranches(_ branches:[NativeExpeditionMap.Branch],
                                  stops:[NativeExpeditionMap.Stop]) -> [NativeExpeditionMap.Branch] {
        let reached = Set(stops.filter(\.complete).map(\.id))
        return branches.filter { reached.contains($0.anchorNodeID) }
    }

    /// Prefer the most recently reached anchor, rather than the earliest
    /// branch in the source list. This does not mark a branch as visited.
    static func nearbyBranches(_ branches:[NativeExpeditionMap.Branch],
                               stops:[NativeExpeditionMap.Stop]) -> [NativeExpeditionMap.Branch] {
        let position = stops.firstIndex { !$0.complete } ?? stops.count
        let indices = Dictionary(uniqueKeysWithValues:stops.enumerated().map { ($0.element.id,$0.offset) })
        return availableBranches(branches,stops:stops).filter {
            guard let anchor = indices[$0.anchorNodeID] else { return false }
            return position-anchor <= 4
        }.sorted {
            let a = indices[$0.anchorNodeID] ?? -1
            let b = indices[$1.anchorNodeID] ?? -1
            return a == b ? $0.id < $1.id : a > b
        }
    }

    static func milestoneKinds(chapterID:String) -> [NativeFocusedAssessmentKind] {
        switch chapterID {
        case "polish-sounds":
            return [.pronunciation,.listening,.reading,.vocabulary,.spokenRecall]
        case "first-sentences":
            return [.writtenRecall,.spokenRecall,.reading,.listening,.vocabulary,.pronunciation]
        case "real-conversations":
            return [.listening,.spokenRecall,.reading,.writtenRecall,.vocabulary,.pronunciation]
        default:
            return [.reading,.listening,.vocabulary,.writtenRecall,.spokenRecall,.pronunciation]
        }
    }

    static func cards(stops:[NativeExpeditionMap.Stop], anchorID:String,
                      kinds:[NativeFocusedAssessmentKind], lessons:[Lesson],
                      records:[String:PracticeRecord], events:[NativePracticeEvent],
                      explicitIntroductions:Set<String>, limit:Int=6, cumulative:Bool=false) -> [NativeFocusedAssessmentCard] {
        guard let index = stops.firstIndex(where:{ $0.id == anchorID && $0.complete }),
              limit > 0 else { return [] }
        let allowed = Set(stops.prefix(index+1).flatMap(\.node.sourceIDs))
        let chapterID = stops[index].chapter.id
        let local = cumulative ? allowed : Set(stops.prefix(index+1).filter { $0.chapter.id == chapterID }.flatMap(\.node.sourceIDs))
        let kinds = Array(kinds.prefix(6))
        var queues = kinds.map { kind in
            let nearby = NativeFocusedAssessmentQueue.snapshot(kind:kind,lessons:lessons,records:records,
                limit:limit,events:events,allowedIDs:allowed,targetIDs:local,
                explicitIntroductions:explicitIntroductions)
            if !nearby.isEmpty { return nearby }
            // Some chapters are entirely sound contrasts; fall back only
            // to familiar earlier vocabulary, never future material.
            return NativeFocusedAssessmentQueue.snapshot(kind:kind,lessons:lessons,records:records,
                limit:limit,events:events,allowedIDs:allowed,
                explicitIntroductions:explicitIntroductions)
        }
        let bound = min(limit,16)
        var result:[NativeFocusedAssessmentCard] = []
        var seen = Set<String>()
        while result.count < bound && queues.contains(where:{ !$0.isEmpty }) {
            for i in queues.indices where !queues[i].isEmpty && result.count < bound {
                let card = queues[i].removeFirst()
                if seen.insert(card.id).inserted { result.append(card) }
            }
        }
        return result
    }
}

/// Same game map on Home and Expedition; no separate progression.
struct NativeMazowieckieExpeditionView: View {
    var compact = false
    @EnvironmentObject private var learner: LocalLearningStore
    @EnvironmentObject private var navigation: LearningNavigation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private struct ExtraReview: Identifiable {
        let id = UUID()
        let title: String
        let cards: [NativeFocusedAssessmentCard]
    }
    @State private var extraReview:ExtraReview?
    @State private var branchID:String?
    @State private var selectedID:String?
    @State private var atlas:NativeExpeditionDetailPaths?
    @State private var attemptedAtlasLoad = false
    @State private var overview:Bool

    init(compact:Bool = false, startsInOverview:Bool = false) {
        self.compact = compact
        _overview = State(initialValue:startsInOverview)
    }
    @State private var pan:CGSize = .zero
    @GestureState private var translation:CGSize = .zero
    private var stops:[NativeExpeditionMap.Stop] { learner.expeditionStops }
    private var next:NativeExpeditionMap.Stop? { stops.first { !$0.complete } }
    private var routeLegs:[NativeExpeditionRoutePlan.Leg] {
        NativeExpeditionRoutePlan.legs(stops:stops)
    }
    private var last:NativeExpeditionMap.Stop? { stops.last { $0.complete } }
    private var focusStops:[NativeExpeditionMap.Stop] {
        [last,next].compactMap { $0 }
    }
    private var selected:NativeExpeditionMap.Stop? {
        stops.first { $0.id == selectedID } ?? next ?? last
    }

    private func cards(anchor:String,kinds:[NativeFocusedAssessmentKind],limit:Int=6,cumulative:Bool=false) -> [NativeFocusedAssessmentCard] {
        NativeExpeditionReviewPlan.cards(stops:stops,anchorID:anchor,kinds:kinds,lessons:learner.lessons,
            records:learner.profile.records,events:learner.profile.practiceJournal?.events ?? [],
            explicitIntroductions:learner.openBookIntroducedIDs,limit:limit,cumulative:cumulative)
    }

    private func availableBranches(_ map:NativeExpeditionMap) -> [NativeExpeditionMap.Branch] {
        NativeExpeditionReviewPlan.availableBranches(map.branches,stops:stops)
    }

    private func nearbyBranches(_ map:NativeExpeditionMap) -> [NativeExpeditionMap.Branch] {
        NativeExpeditionReviewPlan.nearbyBranches(map.branches,stops:stops)
    }

    private func selectBranch(_ branch:NativeExpeditionMap.Branch) {
        branchID = branch.id
        selectedID = nil
        overview = false
        pan = .zero
    }

    private func returnToRoute() {
        branchID = nil
        selectedID = nil
        overview = false
        pan = .zero
    }

    var body: some View {
        if let map = learner.learningExpeditionMap, !stops.isEmpty {
            VStack(alignment:.leading,spacing:12) {
                HStack(alignment:.firstTextBaseline) {
                    Text(map.name).font(.title2.bold())
                    Spacer()
                    Text("\(stops.filter(\.complete).count)/\(stops.count)")
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
                mapWindow(map)
                    .frame(height:compact ? 360 : 440)
                HStack(spacing:16) {
                    Label("Visited",systemImage:"circle.fill").foregroundStyle(NativeExpeditionInk.completed)
                    Label("Open",systemImage:"circle.fill").foregroundStyle(Color(red:0.60,green:0.40,blue:0.01))
                    Label("Locked",systemImage:"circle").foregroundStyle(.secondary)
                }.font(.caption)
                if let last, next != nil {
                    Label("Reached \(last.destination.name)",systemImage:"checkmark.circle.fill")
                        .font(.caption).foregroundStyle(NativeExpeditionInk.completed)
                }
                if let next {
                    VStack(alignment:.leading,spacing:5) {
                        Text("Next · \(next.destination.name)").font(.headline)
                        Text(next.node.title).font(.subheadline).foregroundStyle(.secondary)
                        if let leg = routeLegs.first(where: { !$0.complete }) {
                            Text("Leg \(leg.number) of \(routeLegs.count) · toward \(leg.title)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let journey = learner.unifiedJourney, let core = learner.coreJourney {
                            let coverage = NativeAdaptiveJourneyPlan.coverage(next.node,journey:journey,
                                guided:learner.guidedFoundations,core:core,records:learner.profile.records,
                                explicitIntroductions:learner.openBookIntroducedIDs)
                            if coverage.required > 0 {
                                ProgressView(value:Double(coverage.practised),total:Double(coverage.required))
                                    .tint(NativeExpeditionInk.completed)
                                Text("\(coverage.practised)/\(coverage.required) covered")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Button {
                            navigation.openPractice(.adaptiveJourney(afterNodeID:nil))
                        } label: {
                            Label("Continue",systemImage:"arrow.right")
                                .frame(maxWidth:.infinity)
                        }.buttonStyle(.borderedProminent).tint(NativeExpeditionInk.completed)
                    }
                } else {
                    Label("Mazowieckie completed",systemImage:"checkmark.seal.fill")
                        .font(.headline).foregroundStyle(NativeExpeditionInk.completed)
                    Text("Warszawa reached · all Journey 1 activities covered. Keep practising familiar material.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if compact {
                        Button {
                            navigation.tab = .expedition
                        } label: {
                            Label("View Poland",systemImage:"map").frame(maxWidth:.infinity)
                        }.buttonStyle(.borderedProminent).tint(NativeExpeditionInk.completed)
                    }
                    Button("Continue reviewing") {
                        navigation.openPractice(.adaptiveJourney(afterNodeID:nil))
                    }.buttonStyle(.bordered)
                }
                if let selected, selected.id != next?.id {
                    HStack {
                        VStack(alignment:.leading,spacing:3) {
                            Text(selected.destination.name).font(.subheadline.bold())
                            Text(selected.node.title).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if selected.complete {
                            Button("Revisit") { navigation.openPractice(selected.node.route) }
                                .buttonStyle(.bordered)
                        } else {
                            Text("Ahead").font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(10).background(.quaternary.opacity(0.35),in:RoundedRectangle(cornerRadius:12))
                }
                // A reached milestone stays available after leaving its town.
                // Coverage is not mastery; the formative review is optional.
                if let milestone = NativeExpeditionReviewPlan.milestone(stops:stops,selectedID:selectedID),
                   let leg = routeLegs.first(where: { $0.milestone?.id == milestone.id }) {
                    let review = cards(anchor:milestone.id,
                        kinds:NativeExpeditionReviewPlan.milestoneKinds(chapterID:milestone.chapter.id),
                        limit:milestone.destination.name == "Warszawa" ? 16 : 10,
                        cumulative:milestone.destination.name == "Warszawa")
                    VStack(alignment:.leading,spacing:6) {
                        Label(milestone.destination.name + " reached",systemImage:"flag.checkered")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(NativeExpeditionInk.completed)
                        Text("Leg \(leg.number) · \(leg.covered)/\(leg.stops.count) covered")
                            .font(.caption).foregroundStyle(.secondary)
                        Text(milestone.destination.name == "Warszawa" ? "Journey 1 complete · cumulative review" : milestone.chapter.title)
                            .font(.caption).foregroundStyle(.secondary)
                        if !review.isEmpty {
                            Button {
                                extraReview = .init(title:milestone.destination.name == "Warszawa" ? "Warszawa · Journey 1 capstone" : milestone.destination.name + " · Milestone review",cards:review)
                            } label: {
                                Label("Review · \(review.count) exercises",systemImage:"arrow.clockwise")
                                    .frame(maxWidth:.infinity,alignment:.leading)
                            }.buttonStyle(.bordered)
                            Text("Optional review. Continue travelling whenever you’re ready.")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("No eligible review exercises yet.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
                let nearby = nearbyBranches(map)
                let chosenBranch = availableBranches(map).first { $0.id == branchID }
                if let branch = chosenBranch ?? nearby.first(where: {
                    !cards(anchor:$0.anchorNodeID,kinds:[$0.kind]).isEmpty
                }) ?? nearby.first {
                    let review = cards(anchor:branch.anchorNodeID,kinds:[branch.kind])
                    VStack(alignment:.leading,spacing:5) {
                        Label(branch.name,systemImage:"arrow.triangle.branch")
                            .font(.subheadline.weight(.semibold))
                        if let anchor = stops.first(where:{ $0.id == branch.anchorNodeID }) {
                            Text("Side trip from " + anchor.destination.name + " · " + branch.kind.title)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if review.isEmpty {
                            Text("No eligible exercises for this side trip yet.")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Button("Explore · \(review.count) exercises") {
                                selectBranch(branch)
                                extraReview = .init(title:branch.name + " · " + branch.kind.title,cards:review)
                            }.buttonStyle(.bordered)
                        }
                        if chosenBranch != nil {
                            Button("Back to main route") { returnToRoute() }
                                .font(.caption)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
                if !compact || overview {
                    DisclosureGroup("Itinerary") {
                        ForEach(routeLegs) { leg in
                            DisclosureGroup {
                                ForEach(leg.stops) { stop in
                                    Button { selectedID = stop.id; branchID = nil } label: {
                                        HStack {
                                            Image(systemName:stop.destination.milestone ? "flag.fill" : "circle.fill")
                                                .foregroundStyle(ink(stop))
                                            VStack(alignment:.leading,spacing:2) {
                                                Text(stop.destination.name).font(.subheadline)
                                                Text(stop.node.title).font(.caption).foregroundStyle(.secondary)
                                                if stop.destination.milestone {
                                                    Text("Milestone").font(.caption2).foregroundStyle(.secondary)
                                                }
                                            }
                                            Spacer()
                                            if stop.complete {
                                                Image(systemName:"checkmark").foregroundStyle(NativeExpeditionInk.completed)
                                            } else if stop.id == next?.id {
                                                Text("Next").font(.caption).foregroundStyle(.secondary)
                                            }
                                        }.frame(minHeight:44)
                                    }.buttonStyle(.plain)
                                    .accessibilityValue(stop.complete ? "Covered" : stop.id == next?.id ? "Next" : "Ahead")
                                }
                            } label: {
                                VStack(alignment:.leading,spacing:3) {
                                    HStack {
                                        Text("\(leg.number). Toward \(leg.title)").font(.subheadline.weight(.semibold))
                                        Spacer()
                                        Text("\(leg.covered)/\(leg.stops.count)")
                                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    }
                                    if let milestone = leg.milestone {
                                        Text("Milestone · " + milestone.destination.name)
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }.padding(.vertical,4)
                            }
                        }
                    }
                    if !map.branches.isEmpty {
                        DisclosureGroup("Optional side trips · \(availableBranches(map).count)/\(map.branches.count) unlocked") {
                            ForEach(map.branches) { branch in
                                let reached = availableBranches(map).contains { $0.id == branch.id }
                                Button { selectBranch(branch) } label: {
                                    VStack(alignment:.leading,spacing:3) {
                                        Label(branch.name + " · " + branch.kind.title,
                                            systemImage:reached ? "arrow.triangle.branch" : "lock")
                                            .font(.subheadline)
                                        if let anchor = stops.first(where: { $0.id == branch.anchorNodeID }) {
                                            Text((reached ? "From " : "After ") + anchor.destination.name)
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                    }.frame(minHeight:44)
                                }.buttonStyle(.plain).disabled(!reached)
                            }
                        }
                    }
                }
                VStack(alignment:.leading,spacing:2) {
                    Text("Schematic road-derived learning route · not directions · boundary: Polska GeoJSON (MIT)")
                    if atlas != nil {
                        Link("© OpenStreetMap contributors · Geofabrik · ODbL",
                             destination:URL(string:"https://www.openstreetmap.org/copyright")!)
                    }
                }.font(.caption2).foregroundStyle(.secondary)
            }
            .task {
                guard !attemptedAtlasLoad else { return }
                attemptedAtlasLoad = true
                let width = map.width, height = map.height
                let names = Set(map.destinations.map(\.name)+map.branches.map(\.name))
                let loaded = await Task.detached(priority:.utility) {
                    guard let data = NativeExpeditionDetail.load(width:width,height:height),
                          let grouping = NativeExpeditionFootprints.load(names:names,polygonCount:data.settlements.count)
                    else { return Optional<(NativeExpeditionDetail,NativeExpeditionFootprints)>.none }
                    return (data,grouping)
                }.value
                if let loaded, !Task.isCancelled {
                    atlas = NativeExpeditionDetailPaths(loaded.0,grouping:loaded.1)
                } else if Task.isCancelled {
                    attemptedAtlasLoad = false
                }
            }
            .onChange(of:next?.id) { _,_ in
                selectedID = nil
                branchID = nil
                pan = .zero
            }
            .sheet(item:$extraReview) { review in
                NavigationStack {
                    NativeAdaptiveJourneyScreen(afterNodeID:nil,onCompletion:{
                        extraReview = nil
                        returnToRoute()
                    },
                        preparedCards:review.cards,countsAsAdaptiveInsertion:false,title:review.title)
                        .toolbar {
                            ToolbarItem(placement:.cancellationAction) {
                                Button("Close") { extraReview = nil; returnToRoute() }
                            }
                        }
                }
            }
        }
    }

    private func ink(_ stop:NativeExpeditionMap.Stop) -> Color {
        stop.complete ? NativeExpeditionInk.completed :
            next?.id == stop.id ? NativeExpeditionInk.next : NativeExpeditionInk.ahead
    }

    private func corridorPath(_ corridor:NativeExpeditionMap.Corridor,
                              viewport:NativeExpeditionViewport) -> Path {
        var path = Path()
        let vertices = corridor.vertices
        if let first = vertices.first {
            path.move(to:viewport.point(first))
            for point in vertices.dropFirst() { path.addLine(to:viewport.point(point)) }
        }
        return path
    }

    private func mapWindow(_ map:NativeExpeditionMap) -> some View {
        let stops = self.stops
        let next = stops.first { !$0.complete }
        let last = stops.last { $0.complete }
        let atlas = self.atlas
        let available = availableBranches(map)
        return GeometryReader { proxy in
            let size = proxy.size
            let fit = NativeExpeditionViewport(size:size,mapWidth:CGFloat(map.width),
                mapHeight:CGFloat(map.height),zoom:1,pan:.zero)
            let chosen = available.first { $0.id == branchID }
            let anchor = chosen.flatMap { branch in stops.first { $0.id == branch.anchorNodeID } }
            let localPoints = chosen.map { branch in
                [anchor?.destination.point,branch.point].compactMap { $0 }
            } ?? focusStops.map(\.destination.point)
            let local = NativeExpeditionViewport.local(size:size,mapWidth:CGFloat(map.width),
                mapHeight:CGFloat(map.height),points:localPoints)
            let base = overview ? fit : local
            let viewport = NativeExpeditionViewport(size:size,mapWidth:CGFloat(map.width),
                mapHeight:CGFloat(map.height),zoom:base.zoom,pan:CGSize(
                    width:base.pan.width+pan.width+translation.width,
                    height:base.pan.height+pan.height+translation.height))
            ZStack {
                RoundedRectangle(cornerRadius:18).fill(Color(red:0.97,green:0.97,blue:0.96))
                Canvas { context,_ in
                    var outline = Path()
                    for ring in map.rings {
                        guard let first = ring.first else { continue }
                        outline.move(to:viewport.point(first))
                        for point in ring.dropFirst() { outline.addLine(to:viewport.point(point)) }
                        outline.closeSubpath()
                    }
                    context.fill(outline,with:.color(Color(red:0.96,green:0.96,blue:0.945)),style:FillStyle(eoFill:true))
                    var geography = context
                    geography.clip(to:outline,style:FillStyle(eoFill:true))
                    if let atlas {
                        atlas.draw(context:geography,origin:viewport.origin,scale:viewport.scale)
                    }
                    context.stroke(outline,with:.color(Color(white:0.21)),lineWidth:1.6)
                    // Draw locked roads first, then covered roads, then all
                    // currently open roads. The passive atlas is untouched.
                    // Clip the game ink to the genuine regional boundary.
                    for state in NativeExpeditionTravelState.allCases {
                        for index in stops.indices.dropFirst() {
                            let stop = stops[index]
                            let travel = NativeExpeditionTravelState.main(covered:stop.complete,isNext:stop.id == next?.id)
                            guard travel == state else { continue }
                            let corridor = map.corridors.main[index-1]
                            geography.stroke(corridorPath(corridor,viewport:viewport),with:.color(travel.ink),
                                style:StrokeStyle(lineWidth:travel.routeWidth(overview:overview),
                                    lineCap:.round,lineJoin:.round,
                                    dash:travel.routeDash(overview:overview,schematic:corridor.kind == "schematic")))
                        }
                        for (index,branch) in map.branches.enumerated() {
                            let travel = NativeExpeditionTravelState.sideTrip(unlocked:available.contains { $0.id == branch.id })
                            guard travel == state else { continue }
                            let corridor = map.corridors.branches[index]
                            geography.stroke(corridorPath(corridor,viewport:viewport),with:.color(travel.ink),
                                style:StrokeStyle(lineWidth:travel.routeWidth(overview:overview,optional:true),
                                    lineCap:.round,lineJoin:.round,
                                    dash:travel.routeDash(overview:overview,schematic:corridor.kind == "schematic")))
                        }
                    }
                    // Every authored settlement receives coloured actual
                    // land-use polygons plus a compact size-weighted symbol.
                    // Active symbols are painted last where nearby towns overlap.
                    for state in NativeExpeditionTravelState.allCases {
                        for stop in stops {
                            let travel = NativeExpeditionTravelState.main(covered:stop.complete,isNext:stop.id == next?.id)
                            guard travel == state else { continue }
                            let name = stop.destination.name
                            atlas?.drawFootprint(name,color:travel.ink,context:geography,
                                origin:viewport.origin,scale:viewport.scale)
                            let p = viewport.point(stop.destination.point)
                            let r = NativeExpeditionMapPresentation.markerRadius(name:name,
                                milestone:stop.destination.milestone,footprintArea:atlas?.footprintAreas[name],overview:overview)
                            let mark = Path(ellipseIn:CGRect(x:p.x-r,y:p.y-r,width:r*2,height:r*2))
                            context.fill(mark,with:.color(travel.ink))
                            context.stroke(mark,with:.color(.white),lineWidth:1)
                        }
                        for branch in map.branches {
                            let travel = NativeExpeditionTravelState.sideTrip(unlocked:available.contains { $0.id == branch.id })
                            guard travel == state else { continue }
                            atlas?.drawFootprint(branch.name,color:travel.ink,context:geography,
                                origin:viewport.origin,scale:viewport.scale)
                            let p = viewport.point(branch.point)
                            let r = NativeExpeditionMapPresentation.sideTripRadius(overview:overview)
                            let mark = Path(roundedRect:CGRect(x:p.x-r,y:p.y-r,width:2*r,height:2*r),cornerRadius:1.5)
                            context.fill(mark,with:.color(travel.ink))
                            context.stroke(mark,with:.color(.white),lineWidth:1)
                        }
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:8)
                    .updating($translation) { value,state,_ in state = value.translation }
                    .onEnded { value in
                        let clamped = viewport.clampedPan(CGSize(width:base.pan.width+pan.width+value.translation.width,
                            height:base.pan.height+pan.height+value.translation.height))
                        pan = CGSize(width:clamped.width-base.pan.width,height:clamped.height-base.pan.height)
                    },including:overview ? .none : .all)
                .accessibilityHidden(true)
                let visible = stops.filter { stop in
                    let p = viewport.point(stop.destination.point)
                    return p.x >= 8 && p.y >= 8 && p.x <= size.width-8 && p.y <= size.height-8
                }
                ForEach(visible) { stop in
                    let p = viewport.point(stop.destination.point)
                    let prominent = stop.id == next?.id || stop.id == last?.id || stop.id == selectedID
                    Button { selectedID = stop.id; branchID = nil } label: {
                        // Separate hit targets from visual cartographic marks.
                        Color.clear
                            .frame(width:prominent ? 44 : 26,height:prominent ? 44 : 26)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).position(p)
                    .zIndex(stop.id == next?.id ? 3 : prominent ? 2 : 1)
                    .accessibilityLabel(stop.destination.name + ", " + stop.node.title)
                    .accessibilityValue(stop.complete ? "Visited" : stop.id == next?.id ? "Next" : "Ahead")
                }
                let visibleBranches = map.branches.filter { branch in
                    let p = viewport.point(branch.point)
                    return p.x >= 8 && p.y >= 8 && p.x <= size.width-8 && p.y <= size.height-8
                }
                let mainLabels = visible.map { stop in
                    NativeExpeditionMapPresentation.LabelCandidate(id:stop.id,name:stop.destination.name,
                        point:viewport.point(stop.destination.point),
                        priority:stop.id == next?.id ? 5 : stop.id == selectedID ? 4 :
                            stop.id == last?.id ? 3 : stop.destination.milestone ? 2 : 1,
                        radius:NativeExpeditionMapPresentation.markerRadius(name:stop.destination.name,
                            milestone:stop.destination.milestone,footprintArea:atlas?.footprintAreas[stop.destination.name],overview:overview))
                }
                let sideLabels = visibleBranches.map { branch in
                    NativeExpeditionMapPresentation.LabelCandidate(id:branch.id,name:branch.name,
                        point:viewport.point(branch.point),priority:branchID == branch.id ? 4 :
                            available.contains { $0.id == branch.id } ? 1 : 0,
                        radius:NativeExpeditionMapPresentation.sideTripRadius(overview:overview))
                }
                ForEach(NativeExpeditionMapPresentation.labels(mainLabels+sideLabels,size:size)) { label in
                    Text(label.name)
                        .font(.caption2.weight(label.priority >= 2 ? .semibold : .regular))
                        .foregroundStyle(Color(white:0.15))
                        .padding(.horizontal,2)
                        .background(Color(red:0.97,green:0.97,blue:0.96).opacity(0.9))
                        .fixedSize().position(label.center)
                        .allowsHitTesting(false).accessibilityHidden(true).zIndex(4)
                }
                ForEach(visibleBranches) { branch in
                    let unlocked = available.contains { $0.id == branch.id }
                    let p = viewport.point(branch.point)
                    Button { if unlocked { selectBranch(branch) } } label: {
                        Color.clear.frame(width:26,height:26).contentShape(Rectangle())
                    }.buttonStyle(.plain).position(p)
                    .disabled(!unlocked)
                    .accessibilityLabel(branch.name + ", optional " + branch.kind.title)
                    .accessibilityValue(unlocked ? "Unlocked" : "Locked")
                }
            }
            .clipShape(RoundedRectangle(cornerRadius:18))
            .overlay(alignment:.topTrailing) {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration:0.2)) {
                        overview.toggle()
                        pan = .zero
                    }
                } label: {
                    Label(overview ? "Local" : "Full region",
                          systemImage:overview ? "location" : "arrow.up.left.and.arrow.down.right")
                        .font(.caption.weight(.semibold))
                        .padding(9)
                        .background(Color.white.opacity(0.95),in:RoundedRectangle(cornerRadius:10))
                        .foregroundStyle(Color.black)
                }.buttonStyle(.plain).padding(8)
            }
        }
    }
}
