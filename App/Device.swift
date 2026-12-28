// Connection to this iPhone's own developer service, and location simulation through it.
// Derived from StikDebug (AGPL-3.0), https://github.com/StikDebug/StikDebug

#if os(iOS)
import CoreLocation
import Foundation
import Network
import dnssd
import idevice

/// Turns an error returned by the Rust library into a Swift error.
func check(_ error: UnsafeMutablePointer<IdeviceFfiError>?, _ step: String) throws {
    guard let error else { return }
    defer { idevice_error_free(error) }
    let detail = error.pointee.message.map { String(cString: $0) } ?? "error \(error.pointee.code)"
    throw Failure(message: "\(step): \(detail)")
}

/// All state is confined to `queue`: the library calls block, and its handles are not thread safe.
final class Device: @unchecked Sendable {
    static let pairingFile = URL.documentsDirectory.appending(path: "pairing.plist")
    /// How often to send the same position again. This notices a dropped connection.
    static let refresh = Duration.seconds(5)

    /// iOS refuses a direct connection from an app to its own developer service.
    /// The loopback VPN sends this address back to the iPhone, so it looks like a remote computer.
    private static let address = "10.7.0.1"

    private let queue = DispatchQueue(label: "device", qos: .userInitiated)
    private var adapter: OpaquePointer?
    private var handshake: OpaquePointer?
    private var simulation: OpaquePointer?

    func readiness() async -> Readiness {
        guard FileManager.default.fileExists(atPath: Self.pairingFile.path) else { return .unpaired }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: Loopback.check(address: Self.address)) }
        }
    }

    /// Sets the location, connecting first if there is no working connection.
    func simulate(_ point: Point) async throws {
        try await onQueue { [self] in
            if let simulation {
                do { return try check(location_simulation_set(simulation, point.latitude, point.longitude), "Set location") }
                catch { disconnect() }
            }
            do {
                try connect()
                try check(location_simulation_set(simulation, point.latitude, point.longitude), "Set location")
            } catch {
                disconnect()
                throw error
            }
        }
    }

    func stop() async throws {
        try await onQueue { [self] in
            defer { disconnect() }
            guard let simulation else { return }
            try check(location_simulation_clear(simulation), "Restore the real location")
        }
    }

    private func onQueue(_ body: @escaping () throws -> Void) async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result(catching: body)) }
        }
    }

    // MARK: Connection

    private func connect() throws {
        try openTunnel()
        if (try? openSimulation()) != nil { return }

        // The location service only exists while Apple's developer disk image is mounted.
        // iOS drops it on every restart, so mount it and connect again to see the new services.
        disconnect()
        try openTunnel()
        try mountDiskImage()
        for attempt in 1...5 {
            disconnect()
            do {
                try openTunnel()
                return try openSimulation()
            } catch where attempt < 5 {
                Thread.sleep(forTimeInterval: 1)
            }
        }
    }

    private func disconnect() {
        if let simulation { location_simulation_free(simulation) }
        if let handshake { rsd_handshake_free(handshake) }
        if let adapter { adapter_free(adapter) }
        simulation = nil
        handshake = nil
        adapter = nil
    }

    private func openTunnel() throws {
        guard let port = PortSearch(address: Self.address).run() else {
            throw Failure(message: "This iPhone did not answer. Check the loopback VPN. Without Wi-Fi, turn on Airplane Mode while connecting.")
        }

        var pairing: OpaquePointer?
        try check(rp_pairing_file_read(Self.pairingFile.path, &pairing), "Read pairing")
        defer { rp_pairing_file_free(pairing) }

        var target = sockaddr_in()
        target.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        target.sin_family = sa_family_t(AF_INET)
        target.sin_port = port.bigEndian
        inet_pton(AF_INET, Self.address, &target.sin_addr)
        var newAdapter: OpaquePointer?
        var newHandshake: OpaquePointer?
        let error = withUnsafePointer(to: &target) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                tunnel_create_rppairing($0, socklen_t(MemoryLayout<sockaddr_in>.size), Pairing.hostName,
                                        pairing, nil, nil, &newAdapter, &newHandshake)
            }
        }
        adapter = newAdapter
        handshake = newHandshake
        try check(error, "Connect")
    }

    private func openSimulation() throws {
        var server: OpaquePointer?
        try check(remote_server_connect_rsd(adapter, handshake, &server), "Open developer service")
        // location_simulation_new takes ownership of the server on success.
        if let error = location_simulation_new(server, &simulation) {
            remote_server_free(server)
            try check(error, "Open location service")
        }
    }

    private func mountDiskImage() throws {
        guard let directory = Bundle.main.path(forResource: "DDI", ofType: nil) else {
            throw Failure(message: "The developer disk image is missing from this build.")
        }
        var assets: OpaquePointer?
        try check(cryptex1_assets_load(directory, &assets), "Read developer disk image")
        defer { cryptex1_assets_free(assets) }
        try check(cryptexd_install_ddi(adapter, handshake, assets, nil), "Mount developer disk image (needs internet)")
    }
}

/// Finds the port of this iPhone's pairing service. iOS picks it and announces it over Bonjour, but other
/// iPhones on the Wi-Fi announce theirs too. Ours is the one that answers at `address`.
private final class PortSearch: @unchecked Sendable {
    private let address: String
    private let queue = DispatchQueue(label: "port search")
    private let done = DispatchSemaphore(value: 0)
    private var resolvers: [NWEndpoint: DNSServiceRef] = [:]
    private var connections: [UInt16: NWConnection] = [:]
    private var port: UInt16?

    init(address: String) { self.address = address }

    func run() -> UInt16? {
        let browser = NWBrowser(for: .bonjour(type: "_remotepairing._tcp", domain: "local."), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in results.forEach { self?.resolve($0.endpoint) } }
        browser.start(queue: queue)
        // The usual port, in case Bonjour finds nothing.
        queue.asyncAfter(deadline: .now() + 2) { [weak self] in self?.connect(to: 49152) }
        _ = done.wait(timeout: .now() + 6)
        browser.cancel()
        return queue.sync {
            resolvers.values.forEach { DNSServiceRefDeallocate($0) }
            connections.values.forEach { $0.cancel() }
            return port
        }
    }

    private func resolve(_ endpoint: NWEndpoint) {
        guard resolvers[endpoint] == nil, case .service(let name, let type, let domain, _) = endpoint else { return }
        var resolver: DNSServiceRef?
        let found: DNSServiceResolveReply = { _, _, _, error, _, _, port, _, _, context in
            guard error == kDNSServiceErr_NoError, let context else { return }
            Unmanaged<PortSearch>.fromOpaque(context).takeUnretainedValue().connect(to: UInt16(bigEndian: port))
        }
        guard DNSServiceResolve(&resolver, 0, 0, name, type, domain, found, Unmanaged.passUnretained(self).toOpaque()) == kDNSServiceErr_NoError,
              let resolver else { return }
        DNSServiceSetDispatchQueue(resolver, queue)
        resolvers[endpoint] = resolver
    }

    private func connect(to candidate: UInt16) {
        guard port == nil, connections[candidate] == nil, let endpoint = NWEndpoint.Port(rawValue: candidate) else { return }
        let connection = NWConnection(host: NWEndpoint.Host(address), port: endpoint, using: .tcp)
        connections[candidate] = connection
        connection.stateUpdateHandler = { [weak self] state in
            guard case .ready = state, let self, port == nil else { return }
            port = candidate
            done.signal()
        }
        connection.start(queue: queue)
    }
}

/// Tells whether the loopback VPN works, before anything depends on it.
private enum Loopback {
    static func check(address: String) -> Readiness {
        if reachesItself(through: address) { return .ready("Ready") }
        return hasVPN
            ? .blocked("Another VPN is on. iOS allows one at a time, so switch to Clash Mi while you simulate.", needsVPN: true)
            : .blocked("The loopback VPN is off. Simulating needs it.", needsVPN: true)
    }

    /// Opens a port here and connects to it through the VPN.
    private static func reachesItself(through address: String) -> Bool {
        guard let listener = try? NWListener(using: .tcp) else { return false }
        let queue = DispatchQueue(label: "loopback"), listening = DispatchSemaphore(value: 0), connected = DispatchSemaphore(value: 0)
        listener.newConnectionHandler = { $0.cancel() }
        listener.stateUpdateHandler = { if case .ready = $0 { listening.signal() } }
        listener.start(queue: queue)
        defer { listener.cancel() }
        guard listening.wait(timeout: .now() + 1) == .success, let port = listener.port else { return false }
        let connection = NWConnection(host: NWEndpoint.Host(address), port: port, using: .tcp)
        connection.stateUpdateHandler = { if case .ready = $0 { connected.signal() } }
        connection.start(queue: queue)
        defer { connection.cancel() }
        return connected.wait(timeout: .now() + 1) == .success
    }

    /// iOS has tunnels of its own, but only a VPN gives one an IPv4 address.
    private static var hasVPN: Bool {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return false }
        defer { freeifaddrs(first) }
        return sequence(first: first) { $0?.pointee.ifa_next }.contains { item in
            guard let item = item?.pointee, item.ifa_addr?.pointee.sa_family == sa_family_t(AF_INET) else { return false }
            let name = String(cString: item.ifa_name)
            return ["utun", "ipsec", "ppp"].contains { name.hasPrefix($0) }
        }
    }
}

/// iOS suspends an app soon after it leaves the screen, which would end the simulation.
/// An app that is receiving location updates keeps running.
@MainActor
final class KeepAlive {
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
#endif
