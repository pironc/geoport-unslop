import CoreLocation
import GameController
import Observation

@MainActor @Observable
final class Model {
    enum Status { case idle, pairing, starting, active, stopping }
    enum Mode: String, CaseIterable { case place = "Place", route = "Route", walk = "Walk" }

    private(set) var status = Status.idle
    private(set) var isPaired = FileManager.default.fileExists(atPath: Device.pairingFile.path)
    /// Where the simulation currently puts this iPhone.
    private(set) var live: Point?
    private(set) var error: Failure?

    var mode = Mode.place
    var pin: Point?
    var plan = Plan()
    /// km/h
    var speed = Transport.walk.speed
    private(set) var route: Route?
    private(set) var isPlanning = false

    private(set) var trip: Playback?
    var isPaused = false
    private(set) var isWalking = false
    /// On-screen joystick, from -1 to 1: right and up.
    var stick = SIMD2<Double>.zero
    /// Degrees. Up on the joystick is up on the map, also when the map is rotated.
    var mapHeading = 0.0

    private let device = Device()
    private let pairing = Pairing()
    private let keepAlive = KeepAlive()
    private var task: Task<Void, Never>?
    private var position: Point?

    init() {
        // Lets a controller steer while another app is on screen.
        GCController.shouldMonitorBackgroundEvents = true
    }

    // MARK: Pairing

    func pair() {
        error = nil
        status = .pairing
        keepAlive.start()
        warnIfSuspendable()
        task = Task {
            do {
                try await pairing.run()
                isPaired = true
            } catch {
                report(error)
            }
            keepAlive.stop()
            status = .idle
        }
    }

    func cancelPairing() {
        task?.cancel()
        pairing.cancel()
    }

    // MARK: Planning a route

    /// Runs again each time `plan` changes. The previous run is cancelled.
    func updateRoute() async {
        route = nil
        var points = plan.track ?? plan.stops
        isPlanning = points.count > 1
        guard isPlanning else { return }
        defer { if !Task.isCancelled { isPlanning = false } }
        // The public servers ask for few requests, and stops are often tapped quickly one after the other.
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled else { return }
        error = nil
        if plan.end == .loop, points.first != points.last { points.append(points[0]) }
        do {
            if plan.track == nil, plan.followsStreets {
                points = try await Streets.route(through: points, by: plan.transport)
            }
            guard var route = Route(points) else { return }
            if plan.obeysLimits || plan.obeysLights {
                do {
                    let signs = try await Streets.signs(along: points)
                    route = await Task.detached { [route, plan] in
                        route.adding(signs, limits: plan.obeysLimits, lights: plan.obeysLights)
                    }.value
                } catch {
                    if !Task.isCancelled { self.error = Failure(message: "Speed limits and traffic lights are not available right now. The route works without them.") }
                }
            }
            if !Task.isCancelled { self.route = route }
        } catch {
            if !Task.isCancelled { report(error) }
        }
    }

    // MARK: Simulation

    /// Starts what the current mode offers, also when another simulation is already running.
    func start() {
        switch mode {
        case .place:
            guard let pin else { return }
            position = pin
            trip = nil
            isWalking = false
        case .route:
            guard let route else { return }
            position = route.points[0]
            trip = Playback(route, end: plan.end)
            isPaused = false
            isWalking = false
        case .walk:
            guard let start = live ?? pin else { return }
            position = start
            trip = nil
            isWalking = true
        }
        error = nil
        if status == .idle { run() }
    }

    private func run() {
        status = .starting
        keepAlive.start()
        task = Task {
            var last = ContinuousClock.now
            // Once a second, like a real GPS. This also notices a dropped connection and reopens it.
            while !Task.isCancelled {
                let now = ContinuousClock.now
                move(for: min((now - last) / .seconds(1), 2))
                last = now
                guard let position else { return }
                do {
                    try await device.simulate(latitude: position.latitude, longitude: position.longitude)
                    guard !Task.isCancelled else { return }
                    live = position
                    error = nil
                    warnIfSuspendable()
                    status = .active
                } catch {
                    guard !Task.isCancelled else { return }
                    report(error)
                    guard live != nil else { return end() }
                    status = .starting
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func move(for seconds: Double) {
        if trip != nil {
            guard !isPaused else { return }
            trip?.advance(by: seconds, cruise: speed / 3.6)
            position = trip?.position
        } else if isWalking, let from = position {
            var push = stick
            if let pad = GCController.current?.extendedGamepad?.leftThumbstick {
                let value = SIMD2(Double(pad.xAxis.value), Double(pad.yAxis.value))
                if value.length > 0.15 { push = value }
            }
            guard push.length > 0 else { return }
            let direction = atan2(push.x, push.y) + mapHeading * .pi / 180
            let metres = min(push.length, 1) * speed / 3.6 * seconds
            position = from.moved(SIMD2(sin(direction), cos(direction)) * metres)
        }
    }

    func stop() {
        let previous = task
        previous?.cancel()
        error = nil
        status = .stopping
        task = Task {
            await previous?.value
            do { try await device.stop() } catch { report(error) }
            end()
        }
    }

    private func end() {
        live = nil
        position = nil
        trip = nil
        isWalking = false
        keepAlive.stop()
        status = .idle
    }

    func show(_ message: String) { error = Failure(message: message) }

    private func warnIfSuspendable() {
        guard keepAlive.isDenied else { return }
        error = Failure(message: "Allow location access for geoport-unslop in Settings. Without it, iOS pauses the app when you leave it.")
    }

    private func report(_ error: Error) {
        guard !(error is CancellationError) else { return }
        self.error = error as? Failure ?? Failure(message: error.localizedDescription)
    }
}

/// iOS suspends an app soon after it leaves the screen, which would end the simulation.
/// An app that is receiving location updates keeps running.
@MainActor
private final class KeepAlive {
    private let manager = CLLocationManager()

    var isDenied: Bool { [.denied, .restricted].contains(manager.authorizationStatus) }

    func start() {
        manager.requestWhenInUseAuthorization()
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = true
        manager.startUpdatingLocation()
    }

    func stop() {
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
    }
}
