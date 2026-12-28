// Run with ./test.sh
import Foundation

func expect(_ ok: Bool, _ what: String, line: Int = #line) {
    guard !ok else { return }
    print("FAILED line \(line): \(what)")
    exit(1)
}
func near(_ a: Double, _ b: Double, _ tolerance: Double) -> Bool { abs(a - b) <= tolerance }

// Coordinates
let almaty = Point(latitude: 43.238, longitude: 76.945)
for text in ["43.238, 76.945", "43.238 76.945", " 43.238;76.945 "] { expect(parseCoordinate(text) == almaty, text) }
expect(parseCoordinate("90, -180") != nil, "limits are valid")
for text in ["91, 0", "0, 181", "nan, 0", "inf 0", "10 Downing Street", "48.85", "1, 2, 3", ""] { expect(parseCoordinate(text) == nil, text) }

// Geometry
expect(near(almaty.moved([300, 400]).distance(to: almaty), 500, 0.1), "300 m east and 400 m north is 500 m away")
expect(Point(latitude: 0, longitude: 179.9999).moved([100, 0]).longitude < 0, "crosses the date line")
let side = almaty.moved([50, 10]).nearest(on: almaty, almaty.moved([100, 0]))
expect(near(side.distance, 10, 0.1) && near(side.fraction, 0.5, 0.01), "distance to a line")

// Route
let east = Route([almaty, almaty, almaty.moved([1000, 0])])!
expect(near(east.length, 1000, 0.5) && east.points.count == 21, "1 km in 50 m parts, repeated point dropped")
expect(near(east.position(at: 333).distance(to: almaty), 333, 0.5), "position along the route")
expect(east.position(at: 5000) == east.points.last, "stays at the end")
expect(Route([almaty]) == nil && Route([almaty, almaty]) == nil && Route([]) == nil, "needs two places")
let zigzag = [almaty, almaty.moved([500, 3]), almaty.moved([1000, 0]), almaty.moved([1000, 500])]
expect(Route.simplified(zigzag, tolerance: 10).count == 3, "drops the 3 m bend, keeps the corner")

// Speed limits and lights
let signs = Signs(
    streets: [([almaty.moved([0, 5]), almaty.moved([500, 5])], 10),        // ours, first half
              ([almaty.moved([775, -100]), almaty.moved([775, 100])], 30)], // a street we cross
    lights: [almaty.moved([300, 8]), almaty.moved([310, -8]), almaty.moved([700, 0]), almaty.moved([400, 60])])
let signed = east.adding(signs, limits: true, lights: true)
expect(signed.limit(at: 200) == 10 && signed.limit(at: 775) == nil, "our limit only, not the crossing street's")
expect(signed.lights.count == 2 && near(signed.lights[0], 300, 1), "one light per crossing, none from the next street")
expect(near(parseLimit("60")!, 16.67, 0.01) && near(parseLimit("30 mph")!, 13.41, 0.01) && near(parseLimit("RU:urban")!, 16.67, 0.01), "limits")
expect(parseLimit("none") == nil && parseLimit("signals") == nil && parseLimit("0") == nil, "no limit")

// Playback
func play(_ route: Route, _ end: Playback.End, cruise: Double, seconds: Int, each: (Playback, Double) -> Void = { _, _ in }) -> Playback {
    var trip = Playback(route, end: end)
    for _ in 0..<seconds {
        let before = trip.position
        trip.advance(by: 1, cruise: cruise)
        each(trip, before.distance(to: trip.position))
    }
    return trip
}
var arrival = 0
let once = play(east, .stop, cruise: 10, seconds: 200) { trip, moved in
    expect(moved <= 10.4, "never faster than asked: \(moved)")
    if !trip.isFinished { arrival += 1 }
}
expect(once.isFinished && once.position == east.points.last && (100...125).contains(arrival), "1 km at 10 m/s took \(arrival) s")
var turned = false
_ = play(east, .back, cruise: 10, seconds: 230) { trip, _ in if trip.distance > 990 { turned = true } }
expect(turned, "reaches the far end")
let back = play(east, .back, cruise: 10, seconds: 170)
expect(!back.isFinished && (300...750).contains(back.distance), "is on its way back: \(back.distance)")
let square = Route([almaty, almaty.moved([100, 0]), almaty.moved([100, 100]), almaty.moved([0, 100]), almaty])!
_ = play(square, .loop, cruise: 10, seconds: 300) { trip, moved in expect(moved <= 10.4 && !trip.isFinished, "a loop never jumps or ends") }
_ = play(signed, .stop, cruise: 20, seconds: 45) { trip, _ in if trip.distance < 480 { expect(trip.speed <= 10.4, "obeys the limit: \(trip.speed)") } }
var stops = 0
for _ in 0..<40 {
    var waiting = false
    let trip = play(signed, .stop, cruise: 20, seconds: 300) { trip, _ in
        if trip.wait > 0, !waiting {
            stops += 1
            expect(signed.lights.contains { near($0, trip.distance, 1) }, "waits at a light, not at \(trip.distance)")
        }
        waiting = trip.wait > 0
    }
    expect(trip.isFinished, "arrives despite red lights")
}
expect((20...60).contains(stops), "about half of 80 lights are red: \(stops)")

// GPX
expect(GPX.read(GPX.write(east.points)) == east.points, "reads back what it writes")
let file = "<gpx><wpt lat='1' lon='1'/><trk><trkseg><trkpt lat='43.1' lon='76.9'><ele>800</ele></trkpt><trkpt lat='x' lon='1'/><trkpt lat='43.2' lon='76.8'/></trkseg></trk></gpx>"
expect(GPX.read(Data(file.utf8)).count == 2, "prefers the track, skips bad points")
expect(GPX.read(Data("not xml".utf8)).isEmpty, "not a GPX file")
print("ok")
