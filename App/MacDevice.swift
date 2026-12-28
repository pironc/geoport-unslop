#if os(macOS)
import Foundation

/// Controls an iPhone from the Mac, over cable or Wi-Fi, with Apple's own tool. It comes with Xcode.
// ponytail: starts one process per position (0.4 s). The idevice library also builds for macOS, if Xcode must not be required.
final class Device: @unchecked Sendable {
    /// The iPhone keeps a position until it is cleared, so repeating it only checks the connection.
    static let refresh = Duration.seconds(60)

    private let queue = DispatchQueue(label: "device", qos: .userInitiated)
    private var phone: Phone?

    private struct Phone {
        let id: String
        let name: String
        let isWired: Bool
    }

    func readiness() async -> Readiness {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                do {
                    phone = try findPhone()
                    guard let phone else {
                        return continuation.resume(returning: .blocked("No iPhone found. Connect it with a cable once, unlock it and trust this Mac."))
                    }
                    continuation.resume(returning: .ready("\(phone.name), \(phone.isWired ? "by cable" : "over Wi-Fi")"))
                } catch {
                    continuation.resume(returning: .blocked(error.localizedDescription))
                }
            }
        }
    }

    func simulate(_ point: Point) async throws {
        // With "=", because a negative number would look like an option.
        try await location(["coordinate", "--latitude=\(point.latitude)", "--longitude=\(point.longitude)"])
    }

    func stop() async throws { try await location(["clear"]) }

    /// Waits until it is done, for use while the app quits.
    func stopNow() {
        queue.sync { [self] in
            guard let phone else { return }
            _ = try? Self.run(["device", "simulate", "location", "clear", "--device", phone.id, "--timeout", "5"])
        }
    }

    private func location(_ arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                continuation.resume(with: Result {
                    guard let phone else { throw Failure(message: "No iPhone found.") }
                    _ = try Self.run(["device", "simulate", "location"] + arguments + ["--device", phone.id, "--timeout", "20"])
                })
            }
        }
    }

    private func findPhone() throws -> Phone? {
        struct Answer: Decodable {
            struct Result: Decodable { let devices: [Item] }
            struct Item: Decodable {
                let identifier: String
                let hardwareProperties: Hardware
                let connectionProperties: Connection
                let deviceProperties: Properties
            }
            struct Hardware: Decodable { let reality, platform, marketingName: String? }
            struct Connection: Decodable { let pairingState, transportType: String? }
            struct Properties: Decodable { let name: String? }
            let result: Result
        }
        let output = try Self.run(["list", "devices", "--timeout", "10", "--json-output", "-"])
        guard let answer = try? JSONDecoder().decode(Answer.self, from: output) else {
            throw Failure(message: "Could not read the list of devices from Xcode.")
        }
        // Paired phones that are out of reach are listed too, but without a transport.
        let phones = answer.result.devices.filter {
            $0.hardwareProperties.reality == "physical" && $0.hardwareProperties.platform == "iOS"
                && $0.connectionProperties.pairingState == "paired" && $0.connectionProperties.transportType != nil
        }
        // ponytail: takes the first phone, wired ones first. Add a picker if you connect several.
        guard let best = phones.first(where: { $0.connectionProperties.transportType == "wired" }) ?? phones.first else { return nil }
        return Phone(id: best.identifier, name: best.hardwareProperties.marketingName ?? best.deviceProperties.name ?? "iPhone",
                     isWired: best.connectionProperties.transportType == "wired")
    }

    private static func run(_ arguments: [String]) throws -> Data {
        let process = Process(), output = Pipe(), errors = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/xcrun")
        process.arguments = ["devicectl"] + arguments
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        // Read before waiting: a full pipe would block the tool.
        let result = output.fileHandleForReading.readDataToEndOfFile()
        let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let line = message.split(separator: "\n").first { $0.hasPrefix("ERROR:") }?.dropFirst(6)
                .trimmingCharacters(in: .whitespaces)
            throw Failure(message: line ?? "Xcode’s devicectl tool failed. Install Xcode 27, and open it once.")
        }
        return result
    }
}

/// Keeps macOS from slowing the app down while its window is hidden.
@MainActor
final class KeepAlive {
    let isDenied = false
    private var activity: NSObjectProtocol?

    func start() {
        guard activity == nil else { return }
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Simulating a location")
    }

    func stop() {
        activity.map(ProcessInfo.processInfo.endActivity)
        activity = nil
    }
}
#endif
