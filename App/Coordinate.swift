import Foundation

/// Reads "43.238, 76.945" or "43.238 76.945". Returns nil for anything that is not a valid position.
func parseCoordinate(_ text: String) -> (latitude: Double, longitude: Double)? {
    let parts = text.split { $0 == "," || $0 == ";" || $0.isWhitespace }.map { Double($0) }
    guard parts.count == 2, let latitude = parts[0], let longitude = parts[1],
          (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
    return (latitude, longitude)
}
