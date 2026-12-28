import MapKit
import SwiftUI

@main
struct UnslopApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct ContentView: View {
    @State private var model = Model()
    @State private var camera = MapCameraPosition.userLocation(fallback: .automatic)
    @State private var query = ""
    @State private var isSearching = false
    @State private var results: [MKMapItem] = []

    var body: some View {
        NavigationStack {
            MapReader { map in
                Map(position: $camera) {
                    UserAnnotation()
                    if let pin = model.pin {
                        Marker("", coordinate: pin)
                    }
                }
                .onTapGesture { point in
                    model.pin = map.convert(point, from: .local)
                }
            }
            .safeAreaInset(edge: .bottom) { Controls(model: model) }
            .searchable(text: $query, isPresented: $isSearching,
                        placement: .navigationBarDrawer(displayMode: .always), prompt: "Place or coordinates")
            .searchSuggestions {
                ForEach(results, id: \.self) { item in
                    Button { show(item.location.coordinate) } label: {
                        VStack(alignment: .leading) {
                            Text(item.name ?? "Unnamed place")
                            if let address = item.address?.fullAddress {
                                Text(address).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .tint(.primary)
                }
            }
            .onSubmit(of: .search) {
                if let position = parseCoordinate(query) {
                    show(CLLocationCoordinate2D(latitude: position.latitude, longitude: position.longitude))
                } else if let first = results.first {
                    show(first.location.coordinate)
                }
            }
            .task(id: query) { await search() }
            .navigationTitle("Unslop")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Menu("Setup", systemImage: "ellipsis") {
                    Button("Pair again", systemImage: "iphone") { model.pair() }
                        .disabled(model.status != .idle)
                    Link(destination: VPN.app) { Label("Get Clash Mi", systemImage: "arrow.down.app") }
                    Link(destination: VPN.profile) { Label("Add loopback profile", systemImage: "network") }
                }
            }
        }
    }

    private func show(_ coordinate: CLLocationCoordinate2D) {
        model.pin = coordinate
        camera = .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 2000, longitudinalMeters: 2000))
        isSearching = false
        query = ""
    }

    private func search() async {
        guard !query.isEmpty, parseCoordinate(query) == nil else { return results = [] }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        let found = try? await MKLocalSearch(request: request).start().mapItems
        if !Task.isCancelled { results = found ?? [] }
    }
}

enum VPN {
    static let app = URL(string: "https://apps.apple.com/app/clash-mi/id6744321968")!
    static let connect = URL(string: "clashmi://connect")!
    static let profile = URL(string: "clashmi://install-config?url=https%3A%2F%2Fraw.githubusercontent.com%2FStikDebug%2FStikDebug%2Fa70698fb4d720c8dfcbe98b444e28ebfb8fe2b36%2Floopback.yaml&name=loopback.yaml")!
}

private struct Controls: View {
    let model: Model
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                if let detail {
                    Text(detail).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
                if let error = model.error {
                    Text(error.message).font(.subheadline).foregroundStyle(.red)
                }
            }
            HStack(spacing: 12) { buttons }
                .controlSize(.large)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.regularMaterial)
    }

    private var title: String {
        switch model.status {
        case .pairing: "Waiting for you in Settings"
        case .starting: model.live == nil ? "Connecting…" : "Reconnecting…"
        case .active: "Simulating"
        case .stopping: "Stopping…"
        case .idle: !model.isPaired ? "Not paired yet" : model.pin == nil ? "Real location" : "Selected place"
        }
    }

    private var detail: String? {
        if model.status == .pairing {
            return "Open Privacy & Security › Developer Mode and tap “Pair with \(Pairing.hostName)”."
        }
        guard model.isPaired else { return "Pairing lets the app set this iPhone’s location. You do it once." }
        guard let shown = model.live ?? model.pin else { return "Tap the map or search to choose a place." }
        return String(format: "%.5f, %.5f", shown.latitude, shown.longitude)
    }

    @ViewBuilder private var buttons: some View {
        if model.status == .pairing {
            Button("Cancel", role: .cancel) { model.cancelPairing() }.buttonStyle(.bordered)
        } else if !model.isPaired {
            wide("Pair this iPhone") { model.pair() }
        } else {
            if model.live != nil || model.status == .starting {
                if hasMoved { wide("Move here") { model.simulate() } }
                Button(role: .destructive) { model.stop() } label: { Text("Stop").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
                    .disabled(model.status == .stopping)
            } else {
                wide("Simulate") { model.simulate() }.disabled(model.pin == nil || model.status != .idle)
            }
            if model.error?.needsVPN == true {
                Button("Turn on VPN") {
                    openURL(VPN.connect) { opened in if !opened { openURL(VPN.app) } }
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var hasMoved: Bool {
        guard model.status == .active, let pin = model.pin, let live = model.live else { return false }
        return pin.latitude != live.latitude || pin.longitude != live.longitude
    }

    private func wide(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
    }
}
