import MapKit
import SwiftUI

@main
struct GeoportUnslopApp: App {
    var body: some Scene {
        #if os(macOS)
        Window("geoport-unslop", id: "main") { ContentView() }.defaultSize(width: 900, height: 800)
        #else
        WindowGroup { ContentView() }
        #endif
    }
}

extension Point {
    init(_ coordinate: CLLocationCoordinate2D) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

struct ContentView: View {
    @State private var model = Model()
    @State private var library = Library()
    #if os(macOS)
    @State private var camera = MapCameraPosition.automatic
    #else
    @State private var camera = MapCameraPosition.userLocation(fallback: .automatic)
    #endif
    @State private var visible: MKCoordinateRegion?
    @State private var query = ""
    @State private var isSearching = false
    @State private var results: [MKMapItem] = []
    @State private var showsLibrary = false

    var body: some View {
        NavigationStack {
            map
                .safeAreaInset(edge: .bottom, spacing: 0) { Controls(model: model, showRoute: showRoute) }
                .searchable(text: $query, isPresented: $isSearching, placement: searchPlacement, prompt: "Place or coordinates")
                .searchSuggestions { suggestions }
                .onSubmit(of: .search) {
                    if let point = parseCoordinate(query) ?? results.first.map({ Point($0.location.coordinate) }) { choose(point) }
                }
                .task(id: query) { await search() }
                .task(id: model.plan) { await model.updateRoute() }
                .task { await model.watchReadiness() }
                .navigationTitle("geoport-unslop")
                #if os(macOS)
                .onChange(of: model.live) { follow() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.stopBeforeQuitting()
                }
                #else
                .onChange(of: model.trip != nil || model.isWalking) { _, isMoving in
                    if isMoving { camera = .userLocation(fallback: camera) }
                }
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Button("Saved", systemImage: "bookmark") { showsLibrary = true }
                    }
                    #if os(iOS)
                    ToolbarItem(placement: .primaryAction) { SetupMenu(model: model) }
                    #endif
                }
                .sheet(isPresented: $showsLibrary) { LibraryView(library: library, model: model, open: open) }
        }
    }

    private var searchPlacement: SearchFieldPlacement {
        #if os(macOS)
        .toolbar
        #else
        .navigationBarDrawer(displayMode: .always)
        #endif
    }

    /// Moves the map when the simulated position is about to leave it.
    private func follow() {
        guard let live = model.live?.coordinate, let visible else { return }
        let isInside = abs(live.latitude - visible.center.latitude) < visible.span.latitudeDelta * 0.35
            && abs(live.longitude - visible.center.longitude) < visible.span.longitudeDelta * 0.35
        if !isInside { camera = .region(MKCoordinateRegion(center: live, span: visible.span)) }
    }

    private var map: some View {
        MapReader { proxy in
            Map(position: $camera) {
                #if os(macOS)
                if let live = model.live {
                    Annotation("", coordinate: live.coordinate) {
                        Circle().fill(.blue).stroke(.white, lineWidth: 3).frame(width: 18, height: 18).shadow(radius: 2)
                    }
                }
                #else
                UserAnnotation()
                #endif
                if model.mode == .route {
                    if let route = model.route {
                        MapPolyline(coordinates: route.points.map(\.coordinate)).stroke(.blue, lineWidth: 5)
                        ForEach(route.lights, id: \.self) { light in
                            Annotation("", coordinate: route.position(at: light).coordinate) {
                                Circle().fill(.red).stroke(.white, lineWidth: 2).frame(width: 10, height: 10)
                            }
                        }
                    }
                    ForEach(Array(model.plan.stops.enumerated()), id: \.offset) { index, stop in
                        Marker("", monogram: Text("\(index + 1)"), coordinate: stop.coordinate).tint(.blue)
                    }
                } else if let pin = model.pin {
                    Marker("", coordinate: pin.coordinate)
                }
            }
            .onTapGesture { position in
                if let coordinate = proxy.convert(position, from: .local) { add(Point(coordinate)) }
            }
            .onMapCameraChange {
                model.mapHeading = $0.camera.heading
                visible = $0.region
            }
        }
    }

    private var suggestions: some View {
        ForEach(results, id: \.self) { item in
            Button { choose(Point(item.location.coordinate)) } label: {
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

    /// A tap on the map: a stop in Route mode, otherwise the selected place.
    private func add(_ point: Point) {
        guard model.mode == .route else { return model.pin = point }
        guard model.trip == nil else { return }
        if model.plan.track != nil { model.plan.track = nil }
        model.plan.stops.append(point)
    }

    private func choose(_ point: Point) {
        add(point)
        show([point])
        isSearching = false
        query = ""
    }

    private func open(_ saved: Saved) {
        switch saved.item {
        case .place(let point):
            model.mode = .place
            model.pin = point
            show([point])
        case .route(let plan):
            model.mode = .route
            model.plan = plan
            showRoute()
        }
    }

    private func showRoute() { show(model.plan.track ?? model.plan.stops) }

    private func show(_ points: [Point]) {
        let area = points.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1.coordinate), size: MKMapSize())) }
        guard !area.isNull else { return }
        // At least 2 km across, with room around the edges.
        let least = 2000 * MKMapPointsPerMeterAtLatitude(points[0].latitude)
        camera = .rect(area.insetBy(dx: -max(area.width * 0.2, (least - area.width) / 2), dy: -max(area.height * 0.2, (least - area.height) / 2)))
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

struct LibraryView: View {
    let library: Library
    let model: Model
    let open: (Saved) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var isNaming = false

    private var current: Saved.Item? {
        if model.mode == .route { return model.route == nil ? nil : .route(model.plan) }
        return (model.pin ?? model.live).map { .place($0) }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(library.items) { saved in
                    Button {
                        open(saved)
                        dismiss()
                    } label: {
                        switch saved.item {
                        case .place: Label(saved.name, systemImage: "mappin")
                        case .route: Label(saved.name, systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                        }
                    }
                    .tint(.primary)
                    .disabled(model.trip != nil)
                }
                .onDelete { library.items.remove(atOffsets: $0) }
            }
            .overlay {
                if library.items.isEmpty {
                    ContentUnavailableView("Nothing saved", systemImage: "bookmark",
                                           description: Text("Choose a place or draw a route, then tap Save."))
                }
            }
            .navigationTitle("Saved")
            #if os(macOS)
            .frame(minWidth: 360, minHeight: 320)
            #else
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(model.mode == .route ? "Save route" : "Save place") { isNaming = true }.disabled(current == nil)
                }
            }
            .alert("Name", isPresented: $isNaming) {
                TextField("Name", text: $name)
                Button("Save") {
                    if let current { library.items.append(Saved(name: name.isEmpty ? "Unnamed" : name, item: current)) }
                    name = ""
                }
                Button("Cancel", role: .cancel) { name = "" }
            }
        }
    }
}
