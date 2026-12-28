#if os(iOS)
import SwiftUI

/// Links to the two apps that this one depends on.
enum Links {
    static let clashMi = URL(string: "https://apps.apple.com/app/clash-mi/id6744321968")!
    static let turnOnVPN = URL(string: "clashmi://connect")!
    static let vpnProfile = URL(string: "clashmi://install-config?url=https%3A%2F%2Fraw.githubusercontent.com%2FStikDebug%2FStikDebug%2Fa70698fb4d720c8dfcbe98b444e28ebfb8fe2b36%2Floopback.yaml&name=loopback.yaml")!
    static let sideStore = URL(string: "sidestore://")!
}

/// When the signature of this copy ends. After that, iOS no longer opens the app.
let expiry: Date? = {
    guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
          let data = try? Data(contentsOf: url),
          let start = data.range(of: Data("<?xml".utf8)), let end = data.range(of: Data("</plist>".utf8)),
          start.lowerBound < end.upperBound,
          let plist = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any]
    else { return nil }
    return plist["ExpirationDate"] as? Date
}()

struct SetupMenu: View {
    let model: Model

    var body: some View {
        Menu("Setup", systemImage: "ellipsis") {
            Section(expiry.map { "Works until \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Installed app") {
                Link(destination: Links.sideStore) { Label("Renew in SideStore", systemImage: "arrow.clockwise") }
            }
            Section("Loopback VPN") {
                Link(destination: Links.clashMi) { Label("Get Clash Mi", systemImage: "arrow.down.app") }
                Link(destination: Links.vpnProfile) { Label("Add loopback profile", systemImage: "network") }
            }
            Section {
                Button("Pair again", systemImage: "iphone") { model.pair() }.disabled(model.status != .idle)
            }
        }
    }
}
#endif
