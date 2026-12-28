import Foundation
import GameController
import Observation

struct Failure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Whether a simulation can work right now.
enum Readiness: Equatable {
    case checking
    case ready(String)
    case unpaired
    case blocked(String, needsVPN: Bool = false)
}

@MainActor @Observable
final class Model {
    enum Status { case idle, pairing, starting, active, stopping }
    enum Mode: String, CaseIterable { case place = "Place", route = "Route", walk = "Walk" }

    private(set) var status = Status.idle
    private(set) var readiness = Readiness.checking
    /// Where the simulation currently puts this iPhone.
    private(set) var live: Point?
    private(set) var error: Failure?

    var mode = Mode.place
    var pin: Point?
    var plan = Plan() {
        didSet { if plan.transport != oldValue.transport { speed = plan.transport.speed } }
    }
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
    #if os(iOS)
    private let pairing = Pairing()
    #endif
    private let keepAlive = KeepAlive()
    private var task: Task<Void, Never>?
    private var position: Point?

    init() {
        // Lets a controller steer while another app is on screen.
        GCController.shouldMonitorBackgroundEvents = true
    }

    /// Runs as long as the app is on screen.
    func watchReadiness() async {
        while !Task.isCancelled {
            if status == .idle { readiness = await device.readiness() }
            try? await Task.sleep(for: .seconds(4))
        }
    }

    // MARK: Pairing

    #if os(iOS)
    func pair() {
        error = nil
        status = .pairing
        keepAlive.start()
        warnIfSuspendable()
        task = Task {
            do {
                try await pairing.run()
                readiness = await device.readiness()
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
    #endif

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
            var last = ContinuousClock.now, sent = last
            // Once a second, like a real GPS.
            while !Task.isCancelled {
                let now = ContinuousClock.now
                move(for: min((now - last) / .seconds(1), 2))
                last = now
                guard let position else { return }
                do {
                    if position != live || status != .active || now - sent > Device.refresh {
                        try await device.simulate(position)
                        sent = now
                    }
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
                try? await Task.sleep(until: now + .seconds(1), clock: .continuous)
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

    #if os(macOS)
    /// The iPhone would otherwise keep the simulated position after this app is gone.
    func stopBeforeQuitting() {
        guard live != nil else { return }
        task?.cancel()
        device.stopNow()
    }
    #endif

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
