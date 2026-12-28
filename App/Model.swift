import CoreLocation
import Observation

@MainActor @Observable
final class Model {
    enum Status { case idle, pairing, starting, active, stopping }

    private(set) var status = Status.idle
    private(set) var isPaired = FileManager.default.fileExists(atPath: Device.pairingFile.path)
    /// Where the simulation currently puts this iPhone.
    private(set) var live: CLLocationCoordinate2D?
    private(set) var error: Failure?
    var pin: CLLocationCoordinate2D?

    private let device = Device()
    private let pairing = Pairing()
    private let keepAlive = KeepAlive()
    private var task: Task<Void, Never>?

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

    func simulate() {
        guard let pin else { return }
        let previous = task
        previous?.cancel()
        error = nil
        status = .starting
        keepAlive.start()
        task = Task {
            await previous?.value
            // Sending the position again every few seconds notices a dropped connection and reopens it.
            while !Task.isCancelled {
                do {
                    try await device.simulate(latitude: pin.latitude, longitude: pin.longitude)
                    guard !Task.isCancelled else { return }
                    live = pin
                    error = nil
                    warnIfSuspendable()
                    status = .active
                } catch {
                    guard !Task.isCancelled else { return }
                    report(error)
                    guard live != nil else {
                        keepAlive.stop()
                        status = .idle
                        return
                    }
                    status = .starting
                }
                try? await Task.sleep(for: .seconds(5))
            }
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
            live = nil
            keepAlive.stop()
            status = .idle
        }
    }

    private func warnIfSuspendable() {
        guard keepAlive.isDenied else { return }
        error = Failure(message: "Allow location access for Unslop in Settings. Without it, iOS pauses the app when you leave it.")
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
