import CoreTransferable
import Foundation
import Observation
import UniformTypeIdentifiers

/// Everything needed to draw a route again.
struct Plan: Codable, Hashable {
    /// Places tapped on the map, joined by streets or straight lines.
    var stops: [Point] = []
    /// An imported GPX track, followed exactly.
    var track: [Point]?
    var transport = Transport.walk
    var followsStreets = true
    var obeysLimits = false
    var obeysLights = false
    var end = Playback.End.stop
}

struct Saved: Codable, Identifiable {
    enum Item: Codable {
        case place(Point)
        case route(Plan)
    }
    var id = UUID()
    let name: String
    let item: Item
}

@MainActor @Observable
final class Library {
    private static let file: URL = {
        let folder = URL.applicationSupportDirectory.appending(path: "geoport-unslop")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: "saved.json")
    }()

    var items: [Saved] = (try? JSONDecoder().decode([Saved].self, from: Data(contentsOf: file))) ?? [] {
        didSet { try? JSONEncoder().encode(items).write(to: Self.file, options: .atomic) }
    }
}

extension UTType {
    static let gpx = UTType(filenameExtension: "gpx", conformingTo: .xml) ?? .xml
}

struct GPXFile: Transferable {
    let points: [Point]

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .gpx) { GPX.write($0.points) }
            .suggestedFileName("route.gpx")
    }
}
