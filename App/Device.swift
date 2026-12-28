// Connection to this iPhone's own developer service, and location simulation through it.
// Derived from StikDebug (AGPL-3.0), https://github.com/StikDebug/StikDebug

import Foundation
import Network
import dnssd
import idevice

struct Failure: LocalizedError {
    let message: String
    var needsVPN = false
    var errorDescription: String? { message }
}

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

    /// iOS refuses a direct connection from an app to its own developer service.
    /// The loopback VPN sends this address back to the iPhone, so it looks like a remote computer.
    private static let address = "10.7.0.1"

    private let queue = DispatchQueue(label: "device", qos: .userInitiated)
    private var adapter: OpaquePointer?
    private var handshake: OpaquePointer?
    private var simulation: OpaquePointer?

    /// Sets the location, connecting first if there is no working connection.
    func simulate(latitude: Double, longitude: Double) async throws {
        try await onQueue { [self] in
            if let simulation {
                do { return try check(location_simulation_set(simulation, latitude, longitude), "Set location") }
                catch { disconnect() }
            }
            do {
                try connect()
                try check(location_simulation_set(simulation, latitude, longitude), "Set location")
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
            throw Failure(message: "The loopback VPN is off, or you are on mobile data. Without Wi-Fi, turn on Airplane Mode while connecting.", needsVPN: true)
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
