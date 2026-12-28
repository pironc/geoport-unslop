// Pairs the app with the iPhone it runs on, without a computer (iOS 27 and later).
// Derived from StikDebug (AGPL-3.0), https://github.com/StikDebug/StikDebug

#if os(iOS)
import Foundation
import Network
import idevice

/// The app announces itself as a computer that wants to pair. iOS then lists it in
/// Settings › Privacy & Security › Developer Mode, and connects back once the user taps it.
@MainActor
final class Pairing {
    nonisolated static let hostName = "geoport-unslop"

    private var service: NetService?
    private var listener: Int32 = -1
    private let localNetwork = LocalNetwork()

    func run() async throws {
        let granted = await localNetwork.request()
        try Task.checkCancellation()
        guard granted else {
            throw Failure(message: "Allow Local Network for geoport-unslop in Settings, then try again.")
        }

        var host: OpaquePointer?
        var name: UnsafeMutablePointer<CChar>?
        var txt: UnsafeMutablePointer<UInt8>?
        var txtLength: UInt = 0
        try check(pairable_host_prepare(Self.hostName, nil, true, &host, &name, &txt, &txtLength, nil), "Prepare pairing")
        defer {
            pairable_host_free(host)
            idevice_string_free(name)
            idevice_data_free(txt, txtLength)
        }
        guard let host, let name, let txt else { throw Failure(message: "Could not prepare pairing.") }

        let (socket, port) = try Self.listen()
        listener = socket
        defer { cancel() }

        let service = NetService(domain: "", type: "_remotepairing-pairable-host._tcp.", name: String(cString: name), port: Int32(port))
        service.setTXTRecord(NetService.data(fromTXTRecord: try Self.txtRecord(Data(bytes: txt, count: Int(txtLength)))))
        service.publish()
        self.service = service

        let handle = UInt(bitPattern: host)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try Self.accept(on: socket, host: OpaquePointer(bitPattern: handle)) })
            }
        }
    }

    /// Unblocks whatever `run` is waiting for, which makes it throw.
    func cancel() {
        localNetwork.finish(false)
        service?.stop()
        service = nil
        guard listener >= 0 else { return }
        shutdown(listener, SHUT_RDWR)
        close(listener)
        listener = -1
    }

    nonisolated private static func accept(on listener: Int32, host: OpaquePointer?) throws {
        let connection = Darwin.accept(listener, nil, nil)
        guard connection >= 0 else { throw CancellationError() }
        defer { close(connection) }
        guard isThisPhone(connection) else {
            throw Failure(message: "Another device tried to pair. Tap “Pair with \(hostName)” on this iPhone.")
        }
        var pairing: OpaquePointer?
        try check(pairable_host_accept_fd(host, connection, { _, _ in }, nil, nil, &pairing), "Pair")
        defer { rp_pairing_file_free(pairing) }
        try check(rp_pairing_file_write(pairing, Device.pairingFile.path), "Save pairing")
        // These are credentials for the whole phone: keep them off iCloud and computer backups.
        var file = Device.pairingFile
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try file.setResourceValues(values)
    }

    nonisolated private static func listen() throws -> (socket: Int32, port: UInt16) {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        address.sin_len = UInt8(length)
        address.sin_family = sa_family_t(AF_INET)
        let ok = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, length) == 0 && Darwin.listen(listener, 1) == 0 && getsockname(listener, $0, &length) == 0
            }
        }
        guard listener >= 0, ok else {
            if listener >= 0 { close(listener) }
            throw Failure(message: "Could not open a port for pairing.")
        }
        return (listener, UInt16(bigEndian: address.sin_port))
    }

    /// A connection from this iPhone has the same address at both ends.
    nonisolated private static func isThisPhone(_ connection: Int32) -> Bool {
        func address(_ read: (Int32, UnsafeMutablePointer<sockaddr>?, UnsafeMutablePointer<socklen_t>?) -> Int32) -> in_addr_t? {
            var result = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let status = withUnsafeMutablePointer(to: &result) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { read(connection, $0, &length) }
            }
            return status == 0 ? result.sin_addr.s_addr : nil
        }
        guard let peer = address(getpeername), let local = address(getsockname) else { return false }
        return peer == local
    }

    nonisolated private static func txtRecord(_ plist: Data) throws -> [String: Data] {
        let values = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any] ?? [:]
        return values.compactMapValues { value in
            switch value {
            case let data as Data: data
            case let text as String: Data(text.utf8)
            case let number as NSNumber: Data(number.stringValue.utf8)
            default: nil
            }
        }
    }
}

/// iOS has no API to ask for Local Network access. Finding our own Bonjour service proves it was granted.
@MainActor
private final class LocalNetwork {
    private var continuation: CheckedContinuation<Bool, Never>?

    func request() async -> Bool {
        let type = "_unslop-probe._tcp"
        let listener = try? NWListener(using: .tcp)
        listener?.service = NWListener.Service(name: UUID().uuidString, type: type)
        listener?.newConnectionHandler = { $0.cancel() }
        let browser = NWBrowser(for: .bonjour(type: type, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard !results.isEmpty else { return }
            MainActor.assumeIsolated { self?.finish(true) }
        }
        defer {
            listener?.cancel()
            browser.cancel()
        }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            listener?.start(queue: .main)
            browser.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { self.finish(false) }
        }
    }

    func finish(_ granted: Bool) {
        continuation?.resume(returning: granted)
        continuation = nil
    }
}
#endif
