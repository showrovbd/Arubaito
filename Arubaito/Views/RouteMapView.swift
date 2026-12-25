import SwiftUI
import MapKit
import CoreLocation

/// Light route map for a cached transit plan: home station → work
/// station, drawn from the Routes API encoded polyline (Google
/// Maps-style route line on an Apple MapKit map). Without a
/// polyline it falls back to a straight line between the geocoded
/// stations; if neither works the card simply hides. Tapping opens
/// Google Maps transit directions for the same route.
///
/// Always light (`preferredColorScheme(.light)`) to match the app's
/// white theme, and non-interactive so it never fights the calendar
/// scroll view.
struct RouteMapView: View {
    let plan: TransitService.Plan
    @Environment(\.openURL) private var openURL
    @State private var coordinates: [CLLocationCoordinate2D]

    init(plan: TransitService.Plan) {
        self.plan = plan
        _coordinates = State(initialValue:
            plan.encodedPolyline.map(PolylineDecoder.decode) ?? [])
    }

    private var routeKey: String {
        "\(plan.shiftID)|\(plan.encodedPolyline ?? "")|\(plan.homeStation)|\(plan.workStation)"
    }

    var body: some View {
        Group {
            if coordinates.count >= 2,
               let home = coordinates.first,
               let work = coordinates.last {
                Map(position: .constant(.automatic), interactionModes: []) {
                    MapPolyline(coordinates: coordinates)
                        .stroke(DS.accentDark,
                                style: StrokeStyle(lineWidth: 4,
                                                   lineCap: .round,
                                                   lineJoin: .round))
                    Annotation(plan.homeStation, coordinate: home) {
                        stationMarker(icon: "house.fill",
                                      name: plan.homeStation,
                                      fill: DS.accent)
                    }
                    Annotation(plan.workStation, coordinate: work) {
                        stationMarker(icon: "briefcase.fill",
                                      name: plan.workStation,
                                      fill: DS.sunday)
                    }
                }
                .mapStyle(.standard(elevation: .flat, emphasis: .muted))
                .preferredColorScheme(.light)
                .frame(height: 180)
                .clipShape(RoundedRectangle(cornerRadius: 16,
                                            style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(DS.hairline, lineWidth: 0.5)
                )
                .onTapGesture {
                    if let url = ReminderManager.mapsURL(
                        homeStation: plan.homeStation,
                        workStation: plan.workStation) {
                        openURL(url)
                    }
                }
                .accessibilityLabel(L.t(
                    "Route map from \(plan.homeStation) to \(plan.workStation). Tap to open Google Maps.",
                    "\(plan.homeStation) থেকে \(plan.workStation) রুটের ম্যাপ। Google Maps খুলতে ট্যাপ করো।"))
            }
        }
        .task(id: routeKey) { await syncRouteCoordinates() }
    }

    private func stationMarker(icon: String, name: String,
                               fill: Color) -> some View {
        VStack(spacing: 2) {
            ZStack {
                Circle().fill(fill)
                    .frame(width: 26, height: 26)
                    .overlay(Circle().stroke(Color.white, lineWidth: 2))
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
            }
            Text(name)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.white.opacity(0.92)))
        }
    }

    /// Decode the latest polyline when present; otherwise geocode both
    /// stations and draw a straight line between them.
    private func syncRouteCoordinates() async {
        let decoded = plan.encodedPolyline.map(PolylineDecoder.decode) ?? []
        if decoded.count >= 2 {
            coordinates = decoded
            return
        }
        async let homeTask = StationGeocoder.coordinate(
            for: TransitService.stationAddress(plan.homeStation))
        async let workTask = StationGeocoder.coordinate(
            for: TransitService.stationAddress(plan.workStation))
        let home = await homeTask
        let work = await workTask
        guard !Task.isCancelled else { return }
        if let home, let work {
            coordinates = [home, work]
        } else {
            coordinates = []
        }
    }
}

/// Decodes Google's encoded polyline format into coordinates.
enum PolylineDecoder {
    static func decode(_ encoded: String) -> [CLLocationCoordinate2D] {
        var coordinates: [CLLocationCoordinate2D] = []
        var index = encoded.startIndex
        var latitude = 0
        var longitude = 0

        func nextValue() -> Int? {
            var result = 0
            var shift = 0
            while index < encoded.endIndex {
                guard let byte = encoded[index].asciiValue else { return nil }
                index = encoded.index(after: index)
                let chunk = Int(byte) - 63
                result |= (chunk & 0x1F) << shift
                shift += 5
                if chunk < 0x20 {
                    return (result & 1) != 0 ? ~(result >> 1) : (result >> 1)
                }
            }
            return nil
        }

        while index < encoded.endIndex {
            guard let latDelta = nextValue(),
                  let lngDelta = nextValue() else { break }
            latitude += latDelta
            longitude += lngDelta
            coordinates.append(CLLocationCoordinate2D(
                latitude: Double(latitude) / 1e5,
                longitude: Double(longitude) / 1e5))
        }
        return coordinates
    }
}

/// Tiny CLGeocoder wrapper with an in-memory cache, used only for
/// the straight-line map fallback.
enum StationGeocoder {
    private static let lock = NSLock()
    private static var cache: [String: CLLocationCoordinate2D] = [:]

    static func coordinate(for address: String) async -> CLLocationCoordinate2D? {
        lock.lock()
        let cached = cache[address]
        lock.unlock()
        if let cached { return cached }

        let query = address.lowercased().contains("japan")
            ? address : address + ", Japan"
        let placemarks = try? await CLGeocoder().geocodeAddressString(query)
        guard let coordinate = placemarks?.first?.location?.coordinate
        else { return nil }
        lock.lock()
        cache[address] = coordinate
        lock.unlock()
        return coordinate
    }
}
