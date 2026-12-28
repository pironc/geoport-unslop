// Moving along a path. Plain logic without iOS frameworks, so ./test.sh can check it on the Mac.

import Foundation

struct Point: Codable, Hashable, Sendable {
    var latitude: Double
    var longitude: Double

    private static let metresPerDegree = 111_195.0

    /// Metres east and north from here to `other`. Treats the ground as flat, which is fine within a city.
    func offset(to other: Point) -> SIMD2<Double> {
        let scale = cos((latitude + other.latitude) / 2 * .pi / 180)
        return SIMD2(other.longitude - longitude, other.latitude - latitude) * Self.metresPerDegree * SIMD2(scale, 1)
    }

    func distance(to other: Point) -> Double { offset(to: other).length }

    func moved(_ metres: SIMD2<Double>) -> Point {
        let scale = max(cos(latitude * .pi / 180), 0.01)
        let longitude = longitude + metres.x / Self.metresPerDegree / scale
        return Point(latitude: min(max(latitude + metres.y / Self.metresPerDegree, -89.9), 89.9),
                     longitude: longitude > 180 ? longitude - 360 : longitude < -180 ? longitude + 360 : longitude)
    }

    /// How far this point is from the line between `a` and `b`, and where along that line it is closest (0 to 1).
    func nearest(on a: Point, _ b: Point) -> (distance: Double, fraction: Double) {
        let start = offset(to: a), line = offset(to: b) - start
        let square = (line * line).sum()
        let fraction = square == 0 ? 0 : min(max(-(start * line).sum() / square, 0), 1)
        return ((start + line * fraction).length, fraction)
    }

    func between(_ other: Point, _ fraction: Double) -> Point {
        Point(latitude: latitude + (other.latitude - latitude) * fraction,
              longitude: longitude + (other.longitude - longitude) * fraction)
    }
}

extension SIMD2<Double> {
    var length: Double { (self * self).sum().squareRoot() }
}

/// Speed limits and traffic lights around a route.
struct Signs: Sendable {
    /// Speed limit in metres per second.
    var streets: [(points: [Point], limit: Double)] = []
    var lights: [Point] = []
}

struct Route: Sendable {
    let points: [Point]
    /// Metres from the start to each point.
    let distances: [Double]
    /// Speed limit from each point to the next, in metres per second, where it is known.
    private(set) var limits: [Double?]
    /// Metres from the start to each traffic light.
    private(set) var lights: [Double] = []

    var length: Double { distances.last! }

    /// Splits long straight parts, so that speed limits can change along them.
    init?(_ path: [Point], step: Double = 50) {
        guard var last = path.first else { return nil }
        var points = [last], distances = [0.0]
        for next in path.dropFirst() {
            let distance = last.distance(to: next)
            guard distance > 0.01 else { continue }
            let parts = Int((distance / step).rounded(.up)), start = distances.last!
            for part in 1...parts {
                let fraction = Double(part) / Double(parts)
                points.append(last.between(next, fraction))
                distances.append(start + distance * fraction)
            }
            last = next
        }
        guard points.count > 1 else { return nil }
        self.points = points
        self.distances = distances
        limits = Array(repeating: nil, count: points.count - 1)
    }

    /// The part of the route that contains `distance`.
    private func index(at distance: Double) -> Int {
        var low = 0, high = points.count - 2
        while low < high {
            let middle = (low + high + 1) / 2
            if distances[middle] <= distance { low = middle } else { high = middle - 1 }
        }
        return low
    }

    func position(at distance: Double) -> Point {
        let i = index(at: distance)
        let fraction = (distance - distances[i]) / (distances[i + 1] - distances[i])
        return points[i].between(points[i + 1], min(max(fraction, 0), 1))
    }

    func limit(at distance: Double) -> Double? { limits[index(at: distance)] }

    func adding(_ signs: Signs, limits wantsLimits: Bool, lights wantsLights: Bool) -> Route {
        var result = self
        if wantsLimits {
            for i in limits.indices {
                let middle = points[i].between(points[i + 1], 0.5), direction = points[i].offset(to: points[i + 1])
                var best = 20.0
                for street in signs.streets {
                    for (a, b) in zip(street.points, street.points.dropFirst()) {
                        let distance = middle.nearest(on: a, b).distance
                        guard distance < best else { continue }
                        // Within 30° of our direction. Otherwise it is a street we cross.
                        let other = a.offset(to: b), product = (direction * other).sum()
                        guard abs(product) > 0.866 * direction.length * other.length else { continue }
                        best = distance
                        result.limits[i] = street.limit
                    }
                }
            }
        }
        if wantsLights {
            var found: [Double] = []
            for light in signs.lights {
                var best = 15.0, place: Double?
                for i in limits.indices {
                    let (distance, fraction) = light.nearest(on: points[i], points[i + 1])
                    if distance < best {
                        best = distance
                        place = distances[i] + (distances[i + 1] - distances[i]) * fraction
                    }
                }
                if let place { found.append(place) }
            }
            // One crossing usually has several lights on the map.
            for light in found.sorted() where light - (result.lights.last ?? -.infinity) > 40 { result.lights.append(light) }
        }
        return result
    }

    /// Drops points that are within `tolerance` metres of the simplified line.
    static func simplified(_ points: [Point], tolerance: Double) -> [Point] {
        guard points.count > 2 else { return points }
        var keep = Set([0, points.count - 1]), ranges = [(0, points.count - 1)]
        while let (first, last) = ranges.popLast() {
            guard last - first > 1 else { continue }
            let far = (first + 1..<last).map { ($0, points[$0].nearest(on: points[first], points[last]).distance) }.max { $0.1 < $1.1 }!
            guard far.1 > tolerance else { continue }
            keep.insert(far.0)
            ranges += [(first, far.0), (far.0, last)]
        }
        return keep.sorted().map { points[$0] }
    }
}

/// A trip along a route, with gradual starts and stops, small changes of pace and waits at red lights.
struct Playback {
    enum End: String, CaseIterable, Codable { case stop, back, loop }

    let route: Route
    let end: End
    private(set) var speed = 0.0
    private(set) var wait = 0.0
    private(set) var isFinished = false
    /// Metres since the start of this pass. When going back, that is counted from the far end.
    private var progress = 0.0
    private var isReturning = false
    private var reds: [Double] = []
    private var pace = 1.0

    private static let acceleration = 1.5

    init(_ route: Route, end: End) {
        self.route = route
        self.end = end
        chooseReds()
    }

    var distance: Double { isReturning ? route.length - progress : progress }
    var position: Point { route.position(at: distance) }

    /// `cruise` is the speed in metres per second where there is no known limit.
    mutating func advance(by seconds: Double, cruise: Double) {
        pace = min(max(pace + .random(in: -0.02...0.02), 0.93), 1.03)
        var left = seconds
        while left > 0, !isFinished {
            step(min(left, 0.1), cruise: cruise)
            left -= 0.1
        }
    }

    private mutating func step(_ seconds: Double, cruise: Double) {
        if wait > 0 { return wait -= seconds }
        let target = (route.limit(at: distance) ?? cruise) * pace
        let change = Self.acceleration * seconds
        speed = min(max(target, speed - 2 * change), speed + change)
        let stop = reds.first ?? (end == .loop ? .infinity : route.length)
        speed = min(speed, (2 * Self.acceleration * max(stop - progress, 0)).squareRoot())
        progress += max(speed, 0.2) * seconds

        if let red = reds.first, progress >= red - 0.1 {
            reds.removeFirst()
            speed = 0
            wait = .random(in: 5...40)
        } else if progress >= route.length - (end == .loop ? 0 : 0.1) {
            switch end {
            case .stop:
                progress = route.length
                speed = 0
                isFinished = true
            case .back:
                isReturning.toggle()
                progress = 0
                speed = 0
                chooseReds()
            case .loop:
                progress -= route.length
                chooseReds()
            }
        }
    }

    /// About half of the lights are red when we get there.
    private mutating func chooseReds() {
        let lights = isReturning ? route.lights.reversed().map { route.length - $0 } : route.lights
        reds = lights.filter { $0 > progress + 1 && Bool.random() }
    }
}

enum GPX {
    /// Reads the track of a GPX file, or its route, or its waypoints.
    static func read(_ data: Data) -> [Point] {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.parse()
        return ["trkpt", "rtept", "wpt"].lazy.compactMap { reader.points[$0] }.first ?? []
    }

    static func write(_ points: [Point]) -> Data {
        let track = points.map { "<trkpt lat=\"\($0.latitude)\" lon=\"\($0.longitude)\"/>" }.joined(separator: "\n")
        return Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <gpx version="1.1" creator="geoport-unslop" xmlns="http://www.topografix.com/GPX/1/1"><trk><trkseg>
            \(track)
            </trkseg></trk></gpx>

            """.utf8)
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var points: [String: [Point]] = [:]

        func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            guard let point = parseCoordinate("\(attributes["lat"] ?? ""),\(attributes["lon"] ?? "")") else { return }
            points[element, default: []].append(point)
        }
    }
}

/// Reads "43.238, 76.945" or "43.238 76.945". Returns nil for anything that is not a valid position.
func parseCoordinate(_ text: String) -> Point? {
    let parts = text.split { $0 == "," || $0 == ";" || $0.isWhitespace }.map { Double($0) }
    guard parts.count == 2, let latitude = parts[0], let longitude = parts[1],
          (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
    return Point(latitude: latitude, longitude: longitude)
}

/// Reads an OpenStreetMap speed limit, such as "60", "30 mph" or "RU:urban", as metres per second.
func parseLimit(_ text: String) -> Double? {
    let text = text.lowercased()
    if let number = Double(text.prefix { $0.isNumber || $0 == "." }), number > 0 {
        return text.contains("mph") ? number * 0.44704 : number / 3.6
    }
    // Country defaults. Only the common ones differ enough to matter.
    if text.hasSuffix(":urban") { return (["ru", "kz", "by"].contains(text.prefix(2)) ? 60 : 50) / 3.6 }
    if text.hasSuffix(":rural") { return 90 / 3.6 }
    if text.hasSuffix(":motorway") { return 110 / 3.6 }
    if text.hasSuffix(":living_street") { return 20 / 3.6 }
    return nil
}
