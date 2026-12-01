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
              map.schemaVersion == 2, map.regionID == "mazowieckie",
              map.width.isFinite, map.height.isFinite, map.width > 0, map.height > 0,
              map.destinations.map(\.nodeID) == journey.nodes.map(\.id),
              map.destinations.map(\.chapterID) == journey.chapters.flatMap({ chapter in chapter.nodes.map { _ in chapter.id } }),
              map.destinations.map(\.milestone) == journey.chapters.flatMap({ chapter in chapter.nodes.indices.map { $0 == chapter.nodes.count-1 } }),
              Set(map.destinations.map(\.name)).count == journey.nodes.count,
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
    var scale: CGFloat { fitScale * min(4,max(1,zoom)) }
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

struct NativeMazowieckieExpeditionView: View {
    @EnvironmentObject private var learner: LocalLearningStore
    @EnvironmentObject private var navigation: LearningNavigation
    @State private var selectedID: String?
    @State private var detailPaths: NativeExpeditionDetailPaths?
    @State private var attemptedDetailLoad = false
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @GestureState private var translation: CGSize = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let visited = Color(red:0.12,green:0.38,blue:0.77)
    private let current = Color(red:0.94,green:0.68,blue:0.15)

    var body: some View {
        if let map = learner.learningExpeditionMap {
            let stops = learner.expeditionStops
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
                    let viewport = NativeExpeditionViewport(size:size,mapWidth:CGFloat(map.width),
                        mapHeight:CGFloat(map.height),zoom:zoom,
                        pan:CGSize(width:pan.width+translation.width,height:pan.height+translation.height))
                    let scale = viewport.scale
                    let origin = viewport.origin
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
                            if let detailPaths {
                                var geography = context
                                geography.clip(to:outline,style:FillStyle(eoFill:true))
                                detailPaths.draw(context:geography,origin:origin,scale:scale)
                            } else if let layers = map.layers {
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
                                let destination = stops[index]
                                let done = destination.complete
                                context.stroke(leg,with:.color(done ? visited : Color.gray.opacity(0.65)),
                                    style:StrokeStyle(lineWidth:done ? 3.5 : 1.6,lineCap:.round,dash:done ? [] : [4,5]))
                                // Show actual coverage on the active leg, not XP.
                                if !done, next?.id == destination.id, destination.covered > 0 {
                                    let start = screen(stops[index-1].destination.point,origin:origin,scale:scale)
                                    let finish = screen(destination.destination.point,origin:origin,scale:scale)
                                    let fraction = CGFloat(destination.covered)/CGFloat(max(1,1))
                                    var partial = Path()
                                    partial.move(to:start)
                                    partial.addLine(to:CGPoint(x:start.x+(finish.x-start.x)*fraction,
                                        y:start.y+(finish.y-start.y)*fraction))
                                    context.stroke(partial,with:.color(current),
                                        style:StrokeStyle(lineWidth:3.5,lineCap:.round))
                                }
                            }
                        }
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance:8)
                            .updating($translation) { value,state,_ in state = value.translation }
                            .onEnded { value in
                                pan = viewport.clampedPan(CGSize(width:pan.width+value.translation.width,
                                    height:pan.height+value.translation.height))
                            }, including:zoom > 1 ? .all : .none)
                        .accessibilityHidden(true)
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
                            .accessibilityLabel(stop.destination.name + ", " + stop.node.title)
                            .accessibilityValue(stop.complete ? "Visited" : isCurrent ? "Current destination" : "Ahead")
                            Text(stop.destination.name).font(.system(size:10,weight:.semibold))
                                .foregroundStyle(Color(red:0.18,green:0.23,blue:0.19))
                                .fixedSize()
                                .position(x:point.x+CGFloat(stop.destination.labelX)*30,
                                          y:point.y+CGFloat(stop.destination.labelY)*22)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius:20))
                    .overlay(alignment:.topTrailing) {
                        VStack(spacing:4) {
                            Button {
                                changeZoom(min(4,zoom+0.75),size:size,map:map,focus:selected?.destination.point)
                            } label: { Image(systemName:"plus").frame(width:40,height:40) }
                            .disabled(zoom >= 4).accessibilityLabel("Zoom in")
                            Divider().frame(width:24)
                            Button {
                                changeZoom(max(1,zoom-0.75),size:size,map:map,focus:selected?.destination.point)
                            } label: { Image(systemName:"minus").frame(width:40,height:40) }
                            .disabled(zoom <= 1).accessibilityLabel("Zoom out")
                            Divider().frame(width:24)
                            Button { changeZoom(1,size:size,map:map,focus:nil) } label: {
                                Image(systemName:"arrow.up.left.and.arrow.down.right").frame(width:40,height:40)
                            }.accessibilityLabel("Fit region")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color(red:0.18,green:0.23,blue:0.19))
                        .background(.white.opacity(0.92),in:RoundedRectangle(cornerRadius:12))
                        .padding(8)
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
                        Text(selected.node.title).font(.subheadline)
                        ProgressView(value:Double(selected.covered),total:Double(max(1,1)))
                            .tint(visited)
                        Text("\(selected.covered) of \(1) activities covered")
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
                let reached = stops.filter(\.complete)
                if !reached.isEmpty {
                    VStack(alignment:.leading,spacing:10) {
                        HStack {
                            Text("Your passport").font(.headline)
                            Spacer()
                            Text("\(reached.count) stamps").font(.caption).foregroundStyle(.secondary)
                        }
                        // Stamps are a projection of genuine arrivals. No
                        // invented travel dates, XP, collectible purchase,
                        // separate persistence or second completion system.
                        ScrollView(.horizontal,showsIndicators:false) {
                            HStack(spacing:10) {
                                ForEach(reached) { stop in
                                    Button { selectedID = stop.id } label: {
                                        VStack(spacing:5) {
                                            Image(systemName:"seal.fill").font(.title2)
                                            Text(stop.destination.name)
                                                .font(.caption.weight(.semibold))
                                                .lineLimit(1)
                                        }
                                        .foregroundStyle(visited)
                                        .frame(width:104,height:76)
                                        .background(visited.opacity(0.08),in:RoundedRectangle(cornerRadius:12))
                                        .overlay {
                                            RoundedRectangle(cornerRadius:12)
                                                .strokeBorder(visited.opacity(0.45),style:StrokeStyle(lineWidth:1,dash:[4,3]))
                                        }
                                    }.buttonStyle(.plain)
                                    .accessibilityLabel("Visited " + stop.destination.name)
                                }
                            }.padding(.vertical,2)
                        }
                    }
                }
                // A compact accessible alternative to geographic taps. This
                // also makes closely spaced towns easy to select.
                DisclosureGroup("Your itinerary") {
                    VStack(alignment:.leading,spacing:4) {
                        ForEach(stops) { stop in
                            Button { selectedID = stop.id } label: {
                                HStack(spacing:10) {
                                    Image(systemName:stop.complete ? "checkmark.circle.fill" :
                                        next?.id == stop.id ? "location.circle.fill" : "circle")
                                        .foregroundStyle(stop.complete ? visited : next?.id == stop.id ? current : Color.secondary)
                                    VStack(alignment:.leading,spacing:2) {
                                        Text(stop.destination.name).font(.subheadline.weight(.semibold))
                                        Text(stop.node.title).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text("\(stop.covered)/\(1)")
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }.frame(minHeight:44)
                            }.buttonStyle(.plain)
                                .accessibilityAddTraits(selected?.id == stop.id ? .isSelected : [])
                        }
                    }
                }.font(.subheadline)
                VStack(alignment:.leading,spacing:4) {
                    Text("Learning route, not a road map. Boundary: Polska GeoJSON (MIT).")
                    if detailPaths != nil {
                        Link("© OpenStreetMap contributors · Geofabrik · ODbL",
                             destination:URL(string:"https://www.openstreetmap.org/copyright")!)
                    } else {
                        Text("Waterways and settlements: Natural Earth (public domain).")
                    }
                }.font(.caption2).foregroundStyle(.secondary)
            }
            .task {
                // Optional detail is decoded once; no runtime network.
                guard !attemptedDetailLoad else { return }
                attemptedDetailLoad = true
                let width = map.width, height = map.height
                let prepared = await Task.detached(priority:.utility) {
                    NativeExpeditionDetail.load(width:width,height:height)
                }.value
                if let prepared, !Task.isCancelled {
                    detailPaths = NativeExpeditionDetailPaths(prepared)
                } else if Task.isCancelled {
                    attemptedDetailLoad = false
                }
            }
        }
    }

    private func changeZoom(_ value:CGFloat,size:CGSize,map:NativeExpeditionMap,
                            focus:NativeExpeditionMap.Point?) {
        let viewport = NativeExpeditionViewport(size:size,mapWidth:CGFloat(map.width),
            mapHeight:CGFloat(map.height),zoom:value,pan:pan)
        withAnimation(reduceMotion ? nil : .easeInOut(duration:0.2)) {
            zoom = value
            pan = value == 1 ? .zero : focus.map { viewport.centered(on:$0) } ?? viewport.clampedPan(pan)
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
