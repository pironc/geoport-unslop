// Streets, speed limits and traffic lights from OpenStreetMap. Apple Maps has no directions in many countries.
// These are free public servers. They receive the stops of a route, and nothing else about you.

import Foundation

enum Transport: String, CaseIterable, Codable, Sendable {
    case walk, cycle, drive

    /// Usual speed in km/h.
    var speed: Double { switch self { case .walk: 5; case .cycle: 18; case .drive: 50 } }
    fileprivate var profile: String { switch self { case .walk: "foot"; case .cycle: "bike"; case .drive: "car" } }
}

enum Streets {
    static func route(through stops: [Point], by transport: Transport) async throws -> [Point] {
        struct Answer: Decodable {
            struct Route: Decodable { let geometry: Geometry }
            struct Geometry: Decodable { let coordinates: [[Double]] }
            struct Stop: Decodable { let distance: Double }
            let routes: [Route]?
            let waypoints: [Stop]?
        }
        let path = stops.map { "\($0.longitude),\($0.latitude)" }.joined(separator: ";")
        let url = URL(string: "https://routing.openstreetmap.de/routed-\(transport.profile)/route/v1/driving/\(path)?overview=full&geometries=geojson")!
        let answer: Answer = try await fetch(URLRequest(url: url), from: "The street router")
        guard let line = answer.routes?.first?.geometry.coordinates, line.count > 1 else {
            throw Failure(message: "No streets connect these stops. Turn off Follow streets to use straight lines.")
        }
        // The router moves each stop to the nearest street, however far that is.
        if let far = answer.waypoints?.firstIndex(where: { $0.distance > 1000 }) {
            throw Failure(message: "Stop \(far % stops.count + 1) is more than 1 km from a street. Move it, or turn off Follow streets.")
        }
        return line.map { Point(latitude: $0[1], longitude: $0[0]) }
    }

    static func signs(along points: [Point]) async throws -> Signs {
        struct Answer: Decodable {
            struct Element: Decodable {
                let tags: [String: String]?
                let lat, lon: Double?
                let geometry: [Position]?
            }
            struct Position: Decodable { let lat, lon: Double }
            let elements: [Element]
        }
        let line = Route.simplified(points, tolerance: 10).map { "\($0.latitude),\($0.longitude)" }.joined(separator: ",")
        var request = URLRequest(url: URL(string: "https://overpass-api.de/api/interpreter")!)
        request.httpMethod = "POST"
        request.httpBody = Data("""
            [out:json][timeout:20];
            (way(around:25,\(line))[highway][maxspeed];node(around:25,\(line))[highway=traffic_signals];);
            out tags geom;
            """.utf8)
        let answer: Answer = try await fetch(request, from: "OpenStreetMap")
        var signs = Signs()
        for element in answer.elements {
            if let latitude = element.lat, let longitude = element.lon {
                signs.lights.append(Point(latitude: latitude, longitude: longitude))
            } else if let street = element.geometry, let limit = element.tags?["maxspeed"].flatMap(parseLimit) {
                signs.streets.append((street.map { Point(latitude: $0.lat, longitude: $0.lon) }, limit))
            }
        }
        return signs
    }

    private static func fetch<Answer: Decodable>(_ request: URLRequest, from name: String) async throws -> Answer {
        var request = request
        request.timeoutInterval = 25
        request.setValue("geoport-unslop", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // The router explains a missing route with status 400 and a readable answer.
        guard status == 200 || status == 400, let answer = try? JSONDecoder().decode(Answer.self, from: data) else {
            throw Failure(message: "\(name) is not available right now (\(status)). Try again in a minute.")
        }
        return answer
    }
}
