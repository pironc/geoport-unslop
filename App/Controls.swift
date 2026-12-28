import SwiftUI

/// The panel under the map: what is happening, the options of the current mode, and its buttons.
struct Controls: View {
    @Bindable var model: Model
    let showRoute: () -> Void
    @Environment(\.openURL) private var openURL
    @State private var isImporting = false

    private var isRunning: Bool { model.live != nil || model.status == .starting }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.isPaired, model.status != .pairing {
                Picker("Mode", selection: $model.mode) {
                    ForEach(Model.Mode.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .disabled(model.trip != nil)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                if let detail {
                    Text(detail).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
                if let error = model.error {
                    Text(error.message).font(.subheadline).foregroundStyle(.red)
                }
            }
            if model.isPaired, model.status != .pairing {
                if model.mode == .route { routeOptions }
                if model.mode != .place { speedSlider }
                if model.mode == .walk, model.isWalking { Joystick(value: $model.stick).frame(maxWidth: .infinity) }
            }
            HStack(spacing: 12) { buttons }
                .controlSize(.large)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.regularMaterial)
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.gpx, .xml]) { result in
            guard case .success(let url) = result else { return }
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            let track = (try? Data(contentsOf: url)).map(GPX.read) ?? []
            guard track.count > 1 else { return model.show("This file has no track to follow.") }
            model.plan.stops = []
            model.plan.track = track
            showRoute()
        }
    }

    // MARK: Text

    private var title: String {
        switch model.status {
        case .pairing: return "Waiting for you in Settings"
        case .starting: return model.live == nil ? "Connecting…" : "Reconnecting…"
        case .stopping: return "Stopping…"
        case .active:
            if let trip = model.trip {
                if trip.isFinished { return "Arrived" }
                if model.isPaused { return "Paused" }
                if trip.wait > 0 { return "Red light, \(Int(trip.wait.rounded(.up))) s" }
                return "Moving at \(Int((trip.speed * 3.6).rounded())) km/h"
            }
            return model.isWalking ? "Walking" : "Simulating"
        case .idle:
            if !model.isPaired { return "Not paired yet" }
            switch model.mode {
            case .place: return model.pin == nil ? "Real location" : "Selected place"
            case .walk: return "Walk freely"
            case .route:
                if model.isPlanning { return "Finding the way…" }
                if let route = model.route { return summary(route) }
                return "No route yet"
            }
        }
    }

    private var detail: String? {
        if model.status == .pairing {
            return "Open Privacy & Security › Developer Mode and tap “Pair with \(Pairing.hostName)”."
        }
        guard model.isPaired else { return "Pairing lets the app set this iPhone’s location. You do it once." }
        if let trip = model.trip {
            return "\(kilometres(trip.distance)) of \(kilometres(trip.route.length))"
        }
        if model.mode == .route {
            if model.plan.track != nil { return "Imported track. Tap the map to draw a new route instead." }
            return model.plan.stops.count < 2 ? "Tap the map to add stops, or import a GPX file." : "Tap the map to add another stop."
        }
        if model.mode == .walk, !model.isWalking {
            return model.live == nil && model.pin == nil ? "Tap the map to choose where to start." : "Use the joystick, or an Xbox or PlayStation controller."
        }
        guard let shown = model.live ?? model.pin else { return "Tap the map or search to choose a place." }
        return String(format: "%.5f, %.5f", shown.latitude, shown.longitude)
    }

    private func summary(_ route: Route) -> String {
        let time = Duration.seconds(route.length / (model.speed / 3.6))
        return "\(kilometres(route.length)) · about \(time.formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))"
    }

    private func kilometres(_ metres: Double) -> String {
        "\((metres / 1000).formatted(.number.precision(.fractionLength(metres < 10_000 ? 2 : 1)))) km"
    }

    // MARK: Options

    @ViewBuilder private var routeOptions: some View {
        if model.trip == nil {
            HStack(spacing: 12) {
                Picker("Transport", selection: $model.plan.transport) {
                    Image(systemName: "figure.walk").accessibilityLabel("Walk").tag(Transport.walk)
                    Image(systemName: "bicycle").accessibilityLabel("Cycle").tag(Transport.cycle)
                    Image(systemName: "car.fill").accessibilityLabel("Drive").tag(Transport.drive)
                }
                .pickerStyle(.segmented)
                .onChange(of: model.plan.transport) { _, transport in model.speed = transport.speed }
                Button("Remove last stop", systemImage: "arrow.uturn.backward") { model.plan.stops.removeLast() }
                    .disabled(model.plan.stops.isEmpty)
                    .labelStyle(.iconOnly)
                Menu("Route options", systemImage: "slider.horizontal.3") { routeMenu }
                    .labelStyle(.iconOnly)
            }
        }
    }

    @ViewBuilder private var routeMenu: some View {
        Section {
            Toggle("Follow streets", isOn: $model.plan.followsStreets).disabled(model.plan.track != nil)
            Toggle("Obey speed limits", isOn: $model.plan.obeysLimits)
            Toggle("Stop at traffic lights", isOn: $model.plan.obeysLights)
        }
        Picker("At the end", selection: $model.plan.end) {
            Text("Stay there").tag(Playback.End.stop)
            Text("Go back and forth").tag(Playback.End.back)
            Text("Loop to the start").tag(Playback.End.loop)
        }
        Section {
            Button("Import GPX", systemImage: "square.and.arrow.down") { isImporting = true }
            if let route = model.route {
                ShareLink(item: GPXFile(points: route.points), preview: SharePreview("Route")) {
                    Label("Export GPX", systemImage: "square.and.arrow.up")
                }
            }
            Button("Clear route", systemImage: "trash", role: .destructive) {
                model.plan.stops = []
                model.plan.track = nil
            }
        }
    }

    private var speedSlider: some View {
        HStack(spacing: 12) {
            Slider(value: $model.speed, in: 1...200, step: 1) { Text("Speed") }
            Text("\(Int(model.speed)) km/h").font(.subheadline).monospacedDigit().frame(width: 80, alignment: .trailing)
        }
    }

    // MARK: Buttons

    @ViewBuilder private var buttons: some View {
        if model.status == .pairing {
            Button("Cancel", role: .cancel) { model.cancelPairing() }.buttonStyle(.bordered)
        } else if !model.isPaired {
            main("Pair this iPhone") { model.pair() }
        } else {
            if let trip = model.trip {
                if !trip.isFinished { main(model.isPaused ? "Resume" : "Pause") { model.isPaused.toggle() } }
            } else if let action, model.status != .starting {
                main(action.title) { model.start() }.disabled(!action.isReady || model.status == .stopping)
            }
            if isRunning {
                Button(role: .destructive) { model.stop() } label: { Text("Stop").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
                    .disabled(model.status == .stopping)
            }
            if model.error?.needsVPN == true {
                Button("Turn on VPN") {
                    openURL(Links.turnOnVPN) { opened in if !opened { openURL(Links.clashMi) } }
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var action: (title: String, isReady: Bool)? {
        switch model.mode {
        case .place:
            if model.live == nil { return ("Simulate", model.pin != nil) }
            return model.pin == nil || model.pin == model.live ? nil : ("Move here", true)
        case .route: return ("Start route", model.route != nil)
        case .walk: return model.isWalking ? nil : ("Start walking", model.live != nil || model.pin != nil)
        }
    }

    private func main(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
    }
}

/// Drag the knob to move. Further from the centre is faster.
struct Joystick: View {
    @Binding var value: SIMD2<Double>
    private let radius = 60.0

    var body: some View {
        Circle()
            .fill(.quaternary)
            .overlay {
                Circle().fill(.tint).frame(width: 48, height: 48).offset(x: value.x * radius, y: -value.y * radius)
            }
            .frame(width: radius * 2, height: radius * 2)
            .contentShape(.circle)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    let push = SIMD2(drag.location.x - radius, radius - drag.location.y) / radius
                    value = push / max(push.length, 1)
                }
                .onEnded { _ in value = .zero })
            .onDisappear { value = .zero }
            .accessibilityLabel("Joystick")
    }
}
