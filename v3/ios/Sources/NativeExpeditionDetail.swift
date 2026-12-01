import Foundation
import SwiftUI

/// Separate, optionally bundled, ODbL geographical data. Nothing here
/// contains learner records, a network endpoint for runtime queries, or
/// a game-progress calculation.
struct NativeExpeditionDetail: Decodable, Sendable {
    typealias Coordinate = [Double]
    typealias Line = [Coordinate]
    typealias Polygon = [Line]
    let schemaVersion: Int
    let regionID: String
    let width: Double
    let height: Double
    let sourceURL: String
    let sourceSHA256: String
    let attribution: String
    let license: String
    let roads: [String:[Line]]
    let forests: [Polygon]
    let settlements: [Polygon]
    let waterways: [Line]
    let water: [Polygon]

    static let source = "https://download.geofabrik.de/europe/poland/mazowieckie-261101-free.shp.zip"
    static let licenceURL = "https://opendatacommons.org/licenses/odbl/1-0/"
    static let credit = "© OpenStreetMap contributors; processed by Geofabrik"

    static func decode(_ data:Data,width:Double,height:Double) -> Self? {
        guard data.count <= 8_000_000,
              let value = try? JSONDecoder().decode(Self.self,from:data),
              value.schemaVersion == 1, value.regionID == "mazowieckie",
              value.width == width, value.height == height,
              width == 1000, height == 1041.7,
              value.sourceURL == source, value.license == licenceURL,
              value.attribution == credit, value.sourceSHA256.count == 64,
              value.sourceSHA256.allSatisfy({ "0123456789abcdef".contains($0) }),
              Set(value.roads.keys) == Set(["highway","primary","local"]),
              value.roads.values.allSatisfy({ !$0.isEmpty }),
              !value.forests.isEmpty, !value.settlements.isEmpty,
              !value.waterways.isEmpty, !value.water.isEmpty else { return nil }
        var pointCount = 0
        func validLine(_ line:Line,closed:Bool=false) -> Bool {
            guard line.count >= (closed ? 4 : 2),
                  line.count <= 100_000,
                  !closed || line.first == line.last else { return false }
            pointCount += line.count
            return pointCount <= 600_000 && line.allSatisfy { p in
                p.count == 2 && p[0].isFinite && p[1].isFinite &&
                (0...width).contains(p[0]) && (0...height).contains(p[1])
            }
        }
        for lines in value.roads.values {
            guard lines.count <= 80_000, lines.allSatisfy({ validLine($0) }) else { return nil }
        }
        for layer in [value.forests,value.settlements,value.water] {
            guard layer.count <= 30_000 else { return nil }
            for polygon in layer {
                guard !polygon.isEmpty, polygon.allSatisfy({ validLine($0,closed:true) }) else { return nil }
            }
        }
        guard value.waterways.count <= 20_000,
              value.waterways.allSatisfy({ validLine($0) }) else { return nil }
        return value
    }

    static func load(width:Double,height:Double,bundle:Bundle = .main) -> Self? {
        guard let url = bundle.url(forResource:"mazowieckie-detail",withExtension:"json",
                                   subdirectory:"generated"),
              let size = try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,
              size > 0, size <= 8_000_000,
              let data = try? Data(contentsOf:url) else { return nil }
        return decode(data,width:width,height:height)
    }
}

/// Prebuild one path per display layer. Drag and zoom adjust the Canvas
/// transform, not the GeoJSON decoder or a large SwiftUI view hierarchy.
struct NativeExpeditionDetailPaths {
    let forest: Path
    let settlement: Path
    let water: Path
    let waterways: Path
    let highway: Path
    let primary: Path
    let local: Path

    init(_ detail:NativeExpeditionDetail) {
        func path(_ lines:[NativeExpeditionDetail.Line],closed:Bool=false) -> Path {
            var result = Path()
            for line in lines {
                guard let first = line.first else { continue }
                result.move(to:CGPoint(x:first[0],y:first[1]))
                for point in line.dropFirst() { result.addLine(to:CGPoint(x:point[0],y:point[1])) }
                if closed { result.closeSubpath() }
            }
            return result
        }
        forest = path(detail.forests.flatMap { $0 },closed:true)
        settlement = path(detail.settlements.flatMap { $0 },closed:true)
        water = path(detail.water.flatMap { $0 },closed:true)
        waterways = path(detail.waterways)
        highway = path(detail.roads["highway"] ?? [])
        primary = path(detail.roads["primary"] ?? [])
        local = path(detail.roads["local"] ?? [])
    }

    func draw(context:GraphicsContext,origin:CGPoint,scale:CGFloat) {
        guard scale > 0 else { return }
        var map = context
        map.translateBy(x:origin.x,y:origin.y)
        map.scaleBy(x:scale,y:scale)
        map.fill(forest,with:.color(Color(red:0.71,green:0.77,blue:0.67)),style:FillStyle(eoFill:true))
        map.fill(settlement,with:.color(Color(red:0.53,green:0.55,blue:0.51)),style:FillStyle(eoFill:true))
        map.fill(water,with:.color(Color(red:0.60,green:0.76,blue:0.78)),style:FillStyle(eoFill:true))
        map.stroke(waterways,with:.color(Color(red:0.42,green:0.63,blue:0.68)),
            style:StrokeStyle(lineWidth:0.8/scale,lineCap:.round,lineJoin:.round))
        let road = Color(red:0.42,green:0.44,blue:0.41)
        map.stroke(local,with:.color(road.opacity(0.20)),
            style:StrokeStyle(lineWidth:0.35/scale,lineCap:.round,lineJoin:.round))
        map.stroke(primary,with:.color(road.opacity(0.30)),
            style:StrokeStyle(lineWidth:0.55/scale,lineCap:.round,lineJoin:.round))
        map.stroke(highway,with:.color(road.opacity(0.42)),
            style:StrokeStyle(lineWidth:0.85/scale,lineCap:.round,lineJoin:.round))
    }
}
