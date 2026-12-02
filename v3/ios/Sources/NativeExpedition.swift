import Foundation
import SwiftUI

// Parity implementation of V2's local expedition ledger: effort XP is
// personal/offline only, never a substitute for server-authoritative family XP.
struct PolandRegion: Decodable, Identifiable {
    let id: String
    let name: String
    let path: String
}

enum PolandRegionCatalog {
    static func load(bundle: Bundle = .main) throws -> [PolandRegion] {
        guard let url = bundle.url(forResource: "regions", withExtension: "json",
                                   subdirectory: "generated") else {
            throw CatalogLoadError.missing
        }
        let regions = try JSONDecoder().decode([PolandRegion].self, from: Data(contentsOf: url))
        guard regions.count == 16, Set(regions.map(\.id)).count == 16,
              regions.contains(where: { $0.id == "mazowieckie" }),
              regions.allSatisfy({ !$0.name.isEmpty && !$0.path.isEmpty }) else {
            throw CatalogLoadError.invalid("Source Poland regions changed")
        }
        return regions
    }
}

struct LocalXPEvent: Codable, Identifiable {
    let id: String
    let itemID: String
    let mode: PracticeMode
    let at: Date
    let xp: Int
    let baseXP: Int
    let expeditionXP: Int
    let tier: Int
    let regionID: String
}

struct LocalExpedition: Codable {
    var selectedRegion = "mazowieckie"
    var regionGoals: [String: Int] = [:]
    var events: [LocalXPEvent] = []

    private static let tierXP = [10, 14, 19, 26, 35]

    var totalXP: Int { events.reduce(0) { $0 + $1.xp } }
    var unlocked: Set<String> {
        Set(regionGoals.compactMap { id, goal in regionTotal(id) >= goal ? id : nil })
    }
    func regionTotal(_ id: String) -> Int {
        events.filter { $0.regionID == id }.reduce(0) { $0 + $1.expeditionXP }
    }
    func regionCost(_ id: String) -> Int {
        regionGoals[id] ?? nextCost
    }
    var nextCost: Int {
        Int((300 * pow(1 + 0.22 * Double(regionGoals.count), 1.35) / 10).rounded()) * 10
    }

    mutating func choose(_ id: String, validRegions: Set<String>) {
        guard validRegions.contains(id) else { return }
        selectedRegion = id
    }

    @discardableResult
    mutating func award(itemID: String, mode: PracticeMode, tier: Int, at: Date = Date(),
                        useUTCDay: Bool = false) -> LocalXPEvent? {
        guard (1...5).contains(tier), events.count < 20_000,
              !itemID.isEmpty, itemID.count < 181 else { return nil }
        // Preserve original single-device Calendar.current behavior until
        // the owner explicitly confirms cross-device UTC reconciliation.
        var calendar = useUTCDay ? Calendar(identifier: .gregorian) : Calendar.current
        if useUTCDay { calendar.timeZone = TimeZone(secondsFromGMT: 0)! }
        let date = calendar.dateComponents([.year, .month, .day], from: at)
        guard let year = date.year, let month = date.month, let day = date.day else { return nil }
        let dayKey = String(format: "%04d-%02d-%02d", year, month, day)
        let key = mode.rawValue + ":" + itemID + ":" + dayKey
        guard !events.contains(where: { $0.id == key }) else { return nil }
        let previous = events.filter { $0.itemID == itemID && $0.mode == mode }.count
        let base = Self.tierXP[tier - 1]
        let mapXP = previous == 0 ? base : (previous == 1 ? Int((Double(base) / 2).rounded()) : 0)
        if regionGoals[selectedRegion] == nil {
            regionGoals[selectedRegion] = nextCost
        }
        let event = LocalXPEvent(id: key, itemID: itemID, mode: mode,
                                 at: at, xp: base, baseXP: base,
                                 expeditionXP: mapXP, tier: tier,
                                 regionID: selectedRegion)
        events.append(event)
        return event
    }
}

/// The V2 source SVG uses only M, L and Z. We deliberately reject every
/// unsupported drawing token instead of silently changing region boundaries.
struct RegionOutline: Shape {
    let definition: String
    func path(in rect: CGRect) -> Path {
        let raw = definition.replacingOccurrences(of: "M", with: " M")
            .replacingOccurrences(of: "L", with: " L")
            .replacingOccurrences(of: "Z", with: " Z")
            .split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let scale = min(rect.width / 585.0, rect.height / 555.0)
        let origin = CGPoint(x: (rect.width - 585.0 * scale) / 2,
                             y: (rect.height - 555.0 * scale) / 2)
        var path = Path()
        var index = 0
        while index < raw.count {
            let token = raw[index]
            if token == "Z" {
                path.closeSubpath()
                index += 1
                continue
            }
            guard (token.hasPrefix("M") || token.hasPrefix("L")),
                  raw.indices.contains(index + 1),
                  let x = Double(token.dropFirst()),
                  let y = Double(raw[index + 1]) else {
                return Path()
            }
            let point = CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
            if token.hasPrefix("M") { path.move(to: point) }
            else { path.addLine(to: point) }
            index += 2
        }
        return path
    }
}

/// One voivodeship per fully authored learning journey. A region can
/// never be completed through XP or by a partial/unavailable curriculum.
enum NativeExpeditionJourneyStatus: Equatable {
    case unavailable, travelling, completed

    init(total:Int, covered:Int) {
        if total <= 0 { self = .unavailable }
        else if covered >= total { self = .completed }
        else { self = .travelling }
    }
}

struct NativePolandJourneyOverview: View {
    let regions: [PolandRegion]
    let status: NativeExpeditionJourneyStatus
    let openMazowieckie: () -> Void

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Path through Poland").font(.title2.bold())
            GeometryReader { proxy in
                ZStack {
                    RoundedRectangle(cornerRadius:18)
                        .fill(Color(red:0.97,green:0.97,blue:0.96))
                    ForEach(regions) { region in
                        let active = region.id == "mazowieckie" && status != .unavailable
                        let outline = RegionOutline(definition:region.path)
                        outline.fill(active ? (status == .completed ? NativeExpeditionInk.completed :
                            NativeExpeditionInk.next) : Color.gray.opacity(0.20))
                            .overlay { outline.stroke(Color.gray.opacity(0.7),lineWidth:0.7) }
                            .contentShape(outline)
                            .onTapGesture {
                                if active { openMazowieckie() }
                            }
                            .accessibilityLabel(region.name)
                            .accessibilityValue(active ? (status == .completed ? "Journey completed" :
                                "Current journey") : "Future journey")
                            .accessibilityAddTraits(active ? .isButton : [])
                    }
                }
                .frame(width:proxy.size.width,height:proxy.size.height)
            }
            .aspectRatio(585.0/555.0,contentMode:.fit)
            if status != .unavailable {
                Button(action:openMazowieckie) {
                    HStack {
                        Image(systemName:status == .completed ? "checkmark.circle.fill" : "location.circle.fill")
                            .foregroundStyle(status == .completed ? NativeExpeditionInk.completed :
                                Color(red:0.60,green:0.40,blue:0.01))
                        VStack(alignment:.leading,spacing:3) {
                            Text("Mazowieckie").font(.headline)
                            Text(status == .completed ? "Journey 1 completed" : "Journey 1 · In progress")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName:"arrow.right")
                    }
                    .frame(maxWidth:.infinity,alignment:.leading)
                }.buttonStyle(.bordered)
            }
            Text("Other regions will become available as their learning journeys are developed.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Stats are read-only projections of actual source coverage; unlocked
/// side trips are not visited cities or completed optional reviews.
struct NativeExpeditionStatistics: Equatable {
    let visited: Int
    let destinations: Int
    let milestones: Int
    let milestoneTotal: Int
    let unlockedSideTrips: Int
    let sideTripTotal: Int
    let completedJourneys: Int
    let authoredJourneys: Int
    let xp: Int

    init(stops:[NativeExpeditionMap.Stop],branches:[NativeExpeditionMap.Branch],xp:Int) {
        visited = stops.filter(\.complete).count
        destinations = stops.count
        milestones = stops.filter { $0.complete && $0.destination.milestone }.count
        milestoneTotal = stops.filter { $0.destination.milestone }.count
        unlockedSideTrips = NativeExpeditionReviewPlan.availableBranches(branches,stops:stops).count
        sideTripTotal = branches.count
        authoredJourneys = stops.isEmpty ? 0 : 1
        completedJourneys = !stops.isEmpty && stops.allSatisfy(\.complete) ? 1 : 0
        self.xp = xp
    }
}

struct PolandExpeditionView: View {
    @EnvironmentObject private var learner: LocalLearningStore
    @State private var showingRegion = false
    private var status: NativeExpeditionJourneyStatus {
        .init(total:learner.expeditionStops.count,
              covered:learner.expeditionStops.filter(\.complete).count)
    }
    private var stats: NativeExpeditionStatistics {
        .init(stops:learner.expeditionStops,
              branches:learner.learningExpeditionMap?.branches ?? [],
              xp:learner.expedition.totalXP)
    }

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                if showingRegion {
                    Button { showingRegion = false } label: {
                        Label("All of Poland",systemImage:"chevron.left")
                    }.buttonStyle(.bordered)
                    NativeMazowieckieExpeditionView(startsInOverview:true)
                } else {
                    NativePolandJourneyOverview(regions:learner.regions,status:status,
                        openMazowieckie:{ showingRegion = true })
                }
                VStack(alignment:.leading,spacing:12) {
                    Text("Your expedition").font(.title2.bold())
                    let values = stats
                    if values.destinations > 0 {
                        ProgressView(value:Double(values.visited),total:Double(values.destinations))
                            .tint(NativeExpeditionInk.completed)
                        Text("\(values.visited) of \(values.destinations) cities visited")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:10) {
                        metric("\(values.visited)/\(values.destinations)","Cities visited",symbol:"mappin.circle")
                        metric("\(values.milestones)/\(values.milestoneTotal)","Milestones reached",symbol:"flag")
                        metric("\(values.unlockedSideTrips)/\(values.sideTripTotal)","Side trips unlocked",symbol:"arrow.triangle.branch")
                        metric("\(values.completedJourneys)/\(values.authoredJourneys)","Journeys completed",symbol:"map")
                        metric("\(values.xp)","Personal XP",symbol:"star")
                    }
                    Text("Progress is based on learning activities covered. XP is earned through practice and does not unlock future journeys.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.padding()
        }
        .navigationTitle("Expedition")
    }

    private func metric(_ value:String,_ title:String,symbol:String) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Image(systemName:symbol).foregroundStyle(NativeExpeditionInk.completed)
                .accessibilityHidden(true)
            Text(value).font(.title2.bold().monospacedDigit())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth:.infinity,alignment:.leading)
        .padding(12)
        .background(.quaternary.opacity(0.35),in:RoundedRectangle(cornerRadius:12))
        .accessibilityElement(children:.combine)
    }
}
