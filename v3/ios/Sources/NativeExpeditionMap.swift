import Foundation
import SwiftUI

/// Offline cartographic prototype. Curriculum coverage, not XP or an
/// estimated pronunciation score, determines arrival.
struct NativeExpeditionMap: Decodable {
    struct Point: Decodable { let x: Double; let y: Double }
    struct Destination: Decodable, Identifiable {
        let chapterID: String
        let name: String
        let longitude: Double
        let latitude: Double
        let point: Point
        let labelX: Int
        let labelY: Int
        var id: String { chapterID }
    }
    struct Layers: Decodable {
        struct River: Decodable { let name: String; let points: [Point] }
        struct Lake: Decodable { let name: String; let rings: [[Point]] }
        struct Settlement: Decodable { let name: String; let point: Point }
        let source: String
        let rivers: [River]
        let lakes: [Lake]
        let settlements: [Settlement]
    }
    let layers: Layers?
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
              map.schemaVersion == 1, map.regionID == "mazowieckie",
              map.width.isFinite, map.height.isFinite, map.width > 0, map.height > 0,
              map.destinations.map(\.chapterID) == journey.chapters.map(\.id),
              !map.rings.isEmpty, map.rings.allSatisfy({ $0.count >= 4 && $0.count <= 10_000 }),
              (map.rings.flatMap { $0 } + map.destinations.map(\.point)).allSatisfy({
                  $0.x.isFinite && $0.y.isFinite &&
                  (0...map.width).contains($0.x) && (0...map.height+0.1).contains($0.y)
              }), map.validLayers else { return nil }
        return map
    }

    private var validLayers: Bool {
        guard let layers else { return true }
        let points = layers.rivers.flatMap(\.points) + layers.lakes.flatMap { $0.rings.flatMap { $0 } }
            + layers.settlements.map(\.point)
        return layers.rivers.count <= 100 && layers.lakes.count <= 100 &&
            layers.settlements.count <= 100 && points.count <= 15_000 &&
            points.allSatisfy { $0.x.isFinite && $0.y.isFinite &&
                abs($0.x) < 100_000 && abs($0.y) < 100_000 }
    }

    struct Stop: Identifiable {
        let destination: Destination
        let chapter: NativeUnifiedJourneyChapter
        let covered: Int
        var id: String { destination.id }
        var complete: Bool { covered == chapter.nodes.count }
    }

    /// The forward prefix is authoritative. Optional later visits do not
    /// teleport the learner or artificially mark intermediate towns visited.
    func stops(journey: NativeUnifiedJourney, coveredPrefix: Int) -> [Stop] {
        var remaining = max(0, coveredPrefix)
        return zip(destinations,journey.chapters).map { destination, chapter in
            let count = min(remaining, chapter.nodes.count)
            remaining -= count
            return Stop(destination:destination,chapter:chapter,covered:count)
        }
    }
}

struct NativeMazowieckieExpeditionView: View {
    @EnvironmentObject private var learner: LocalLearningStore
    @EnvironmentObject private var navigation: LearningNavigation
    @State private var selectedID: String?
    private let visited = Color(red:0.20,green:0.49,blue:0.36)
    private let current = Color(red:0.68,green:0.46,blue:0.12)

    var body: some View {
        if let journey = learner.unifiedJourney,
           let map = NativeExpeditionMap.load(journey:journey) {
            let stops = map.stops(journey:journey,coveredPrefix:learner.adaptiveJourneyCoveredCount)
            let next = stops.first { !$0.complete }
            let selected = stops.first { $0.id == selectedID } ?? next ?? stops.last
            VStack(alignment:.leading,spacing:12) {
                HStack(alignment:.firstTextBaseline) {
                    Text(map.name).font(.title2.bold())
                    Spacer()
                    Text("\(stops.filter(\.complete).count) / \(stops.count) visited")
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
                Text("Discover Poland as you learn.").font(.subheadline).foregroundStyle(.secondary)
                GeometryReader { proxy in
                    let size = proxy.size
                    let pad: CGFloat = 38
                    let scale = min(max(1,size.width-2*pad)/CGFloat(map.width),
                                    max(1,size.height-2*pad)/CGFloat(map.height))
                    let origin = CGPoint(x:(size.width-CGFloat(map.width)*scale)/2,
                                         y:(size.height-CGFloat(map.height)*scale)/2)
                    ZStack {
                        RoundedRectangle(cornerRadius:20).fill(Color(red:0.95,green:0.94,blue:0.90))
                        Canvas { context,_ in
                            var outline = Path()
                            for ring in map.rings {
                                guard let first = ring.first else { continue }
                                outline.move(to: screen(first,origin:origin,scale:scale))
                                for point in ring.dropFirst() { outline.addLine(to:screen(point,origin:origin,scale:scale)) }
                                outline.closeSubpath()
                            }
                            context.fill(outline,with:.color(Color(red:0.88,green:0.91,blue:0.85)),style:FillStyle(eoFill:true))
                            if let layers = map.layers {
                                var geography = context
                                geography.clip(to:outline,style:FillStyle(eoFill:true))
                                let water = Color(red:0.42,green:0.63,blue:0.68)
                                for river in layers.rivers {
                                    let line = shape(river.points,origin:origin,scale:scale)
                                    geography.stroke(line,with:.color(water.opacity(0.7)),
                                        style:StrokeStyle(lineWidth:1.3,lineCap:.round,lineJoin:.round))
                                }
                                for lake in layers.lakes {
                                    var polygon = Path()
                                    for ring in lake.rings {
                                        polygon.addPath(shape(ring,origin:origin,scale:scale,closed:true))
                                    }
                                    geography.fill(polygon,with:.color(water.opacity(0.6)),style:FillStyle(eoFill:true))
                                }
                                for place in layers.settlements {
                                    let p = screen(place.point,origin:origin,scale:scale)
                                    geography.fill(Path(ellipseIn:CGRect(x:p.x-2,y:p.y-2,width:4,height:4)),
                                                   with:.color(Color(red:0.34,green:0.36,blue:0.33).opacity(0.6)))
                                }
                            }
                            context.stroke(outline,with:.color(Color(red:0.36,green:0.41,blue:0.36)),lineWidth:1.2)
                            for index in stops.indices.dropFirst() {
                                var leg = Path()
                                leg.move(to:screen(stops[index-1].destination.point,origin:origin,scale:scale))
                                leg.addLine(to:screen(stops[index].destination.point,origin:origin,scale:scale))
                                let done = stops[index].complete
                                context.stroke(leg,with:.color(done ? visited : Color.gray.opacity(0.65)),
                                    style:StrokeStyle(lineWidth:done ? 3.5 : 1.6,lineCap:.round,dash:done ? [] : [4,5]))
                            }
                        }.accessibilityHidden(true)
                        ForEach(stops) { stop in
                            let point = screen(stop.destination.point,origin:origin,scale:scale)
                            let isCurrent = next?.id == stop.id
                            let ink = stop.complete ? visited : isCurrent ? current : Color.gray
                            Button { selectedID = stop.id } label: {
                                Image(systemName:stop.complete ? "checkmark.circle.fill" : isCurrent ? "location.circle.fill" : "circle.fill")
                                    .font(.system(size:isCurrent ? 23 : 17))
                                    .foregroundStyle(ink)
                                    .padding(9)
                                    .background(.white.opacity(0.86),in:Circle())
                                    .overlay { Circle().stroke(selected?.id == stop.id ? ink : .clear,lineWidth:2) }
                                    .frame(width:44,height:44)
                            }
                            .buttonStyle(.plain)
                            .position(point)
                            .accessibilityLabel(stop.destination.name + ", " + stop.chapter.title)
                            .accessibilityValue(stop.complete ? "Visited" : isCurrent ? "Current destination" : "Ahead")
                            Text(stop.destination.name).font(.system(size:10,weight:.semibold))
                                .foregroundStyle(Color(red:0.18,green:0.23,blue:0.19))
                                .fixedSize()
                                .position(x:point.x+CGFloat(stop.destination.labelX)*30,
                                          y:point.y+CGFloat(stop.destination.labelY)*22)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                }
                .frame(height:430)
                HStack(spacing:16) {
                    Label("Visited",systemImage:"checkmark.circle.fill").foregroundStyle(visited)
                    Label("Current",systemImage:"location.circle.fill").foregroundStyle(current)
                    Label("Ahead",systemImage:"circle").foregroundStyle(.secondary)
                }.font(.caption)
                if let selected {
                    VStack(alignment:.leading,spacing:8) {
                        Text(selected.destination.name).font(.headline)
                        Text(selected.chapter.title).font(.subheadline)
                        ProgressView(value:Double(selected.covered),total:Double(max(1,selected.chapter.nodes.count)))
                            .tint(visited)
                        Text("\(selected.covered) of \(selected.chapter.nodes.count) activities covered")
                            .font(.caption).foregroundStyle(.secondary)
                        if next?.id == selected.id {
                            Button { navigation.openPractice(.adaptiveJourney(afterNodeID:nil)) } label: {
                                Label("Continue your journey",systemImage:"arrow.right").frame(maxWidth:.infinity)
                            }.buttonStyle(.borderedProminent).tint(visited)
                        } else {
                            Text(selected.complete ? "Destination reached" : "A destination ahead")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding().frame(maxWidth:.infinity,alignment:.leading)
                        .background(.thinMaterial,in:RoundedRectangle(cornerRadius:16))
                }
                Text("Learning route, not a road map. Boundary: Polska GeoJSON (MIT); waterways and settlements: Natural Earth (public domain).")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func shape(_ points:[NativeExpeditionMap.Point],origin:CGPoint,scale:CGFloat,closed:Bool=false) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to:screen(first,origin:origin,scale:scale))
        for point in points.dropFirst() { path.addLine(to:screen(point,origin:origin,scale:scale)) }
        if closed { path.closeSubpath() }
        return path
    }

    private func screen(_ point:NativeExpeditionMap.Point,origin:CGPoint,scale:CGFloat) -> CGPoint {
        CGPoint(x:origin.x+CGFloat(point.x)*scale,y:origin.y+CGFloat(point.y)*scale)
    }
}
