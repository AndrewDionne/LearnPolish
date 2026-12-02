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

/// Town grouping refers only to the exact reviewed land-use database.
/// A missing town footprint is represented by a small point, never
/// an invented municipal boundary.
struct NativeExpeditionFootprints: Decodable, Sendable {
    static let detailSHA = "678e8bbbe8d166c0b6868a7764253036e2ef172a0b13d0749d0ce36bec1e2c95"
    let schemaVersion: Int
    let detailSHA256: String
    let towns: [String:[Int]]

    static func decode(_ data:Data, names:Set<String>, polygonCount:Int) -> Self? {
        guard data.count <= 64_000,
              let value = try? JSONDecoder().decode(Self.self,from:data),
              value.schemaVersion == 1, value.detailSHA256 == detailSHA,
              Set(value.towns.keys) == names, names.count == 43,
              polygonCount == 3687 else { return nil }
        let indices = value.towns.values.flatMap { $0 }
        guard indices.count == 452, Set(indices).count == indices.count,
              indices.allSatisfy({ (0..<polygonCount).contains($0) }),
              value.towns["Warszawa"]?.count == 166,
              value.towns["Łochów"]?.isEmpty == true else { return nil }
        return value
    }

    static func load(names:Set<String>,polygonCount:Int,bundle:Bundle = .main) -> Self? {
        guard let url = bundle.url(forResource:"mazowieckie-footprints",withExtension:"json",
                                   subdirectory:"generated"),
              let size = try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,
              size > 0, size <= 64_000,
              let data = try? Data(contentsOf:url) else { return nil }
        return decode(data,names:names,polygonCount:polygonCount)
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
    let footprints: [String:Path]
    let footprintAreas: [String:CGFloat]

    init(_ detail:NativeExpeditionDetail, grouping:NativeExpeditionFootprints? = nil) {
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
        // Polygon ring areas in the existing projected units. The first
        // ring is the exterior and subsequent rings are holes.
        func area(_ ring:NativeExpeditionDetail.Line) -> Double {
            abs(zip(ring,ring.dropFirst()).reduce(0.0) { sum,pair in
                sum + pair.0[0]*pair.1[1] - pair.1[0]*pair.0[1]
            }) / 2
        }
        var groups: [String:Path] = [:]
        var areas: [String:CGFloat] = [:]
        if let grouping {
            for (name,indices) in grouping.towns where !indices.isEmpty {
                guard indices.allSatisfy({ detail.settlements.indices.contains($0) }) else { continue }
                groups[name] = path(indices.flatMap { detail.settlements[$0] },closed:true)
                areas[name] = CGFloat(indices.reduce(0.0) { sum,index in
                    let polygon = detail.settlements[index]
                    guard let outer = polygon.first else { return sum }
                    return sum + max(0,area(outer)-polygon.dropFirst().reduce(0.0) { $0 + area($1) })
                })
            }
        }
        footprints = groups
        footprintAreas = areas
    }

    /// A quiet geographic backdrop, not a road atlas. Preserve major natural
    /// features and corridors; leave detailed local streets in the source
    /// asset for learning-path derivation rather than display.
    func draw(context:GraphicsContext,origin:CGPoint,scale:CGFloat) {
        guard scale > 0 else { return }
        var map = context
        map.translateBy(x:origin.x,y:origin.y)
        map.scaleBy(x:scale,y:scale)
        map.fill(forest,with:.color(Color(red:0.90,green:0.91,blue:0.88)),style:FillStyle(eoFill:true))
        map.fill(water,with:.color(Color(red:0.88,green:0.90,blue:0.90)),style:FillStyle(eoFill:true))
        // Non-learning settlements are deliberately quiet.
        map.fill(settlement,with:.color(Color(white:0.89)),style:FillStyle(eoFill:true))
        map.stroke(waterways,with:.color(Color(red:0.79,green:0.82,blue:0.82)),
            style:StrokeStyle(lineWidth:0.45/scale,lineCap:.round,lineJoin:.round))
        map.stroke(primary,with:.color(Color(white:0.88)),
            style:StrokeStyle(lineWidth:0.30/scale,lineCap:.round,lineJoin:.round))
        map.stroke(highway,with:.color(Color(white:0.81)),
            style:StrokeStyle(lineWidth:0.45/scale,lineCap:.round,lineJoin:.round))
    }

    func drawFootprint(_ name:String,color:Color,context:GraphicsContext,origin:CGPoint,scale:CGFloat) {
        guard let footprint = footprints[name], scale > 0 else { return }
        var map = context
        map.translateBy(x:origin.x,y:origin.y)
        map.scaleBy(x:scale,y:scale)
        // Warsaw's reviewed atlas highlight reads as isolated outlined
        // parcels. Give that major destination a bounded same-ink emphasis
        // on the existing genuine polygon contours, not a city-wide fill.
        // Width is in projected map units, capped in screen points; no new
        // geographic polygon or administrative extent is inferred.
        if name == "Warszawa" {
            let emphasis = min(CGFloat(1.6),CGFloat(3.0)/scale)
            map.stroke(footprint,with:.color(color),
                style:StrokeStyle(lineWidth:emphasis,lineCap:.round,lineJoin:.round))
            map.fill(footprint,with:.color(color),style:FillStyle(eoFill:true))
        } else {
            map.fill(footprint,with:.color(color),style:FillStyle(eoFill:true))
            map.stroke(footprint,with:.color(color),
                style:StrokeStyle(lineWidth:0.28/scale,lineCap:.round,lineJoin:.round))
        }

    }
}
