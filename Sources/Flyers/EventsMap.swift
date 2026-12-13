import AppKit
import CoreLocation
import FlyersCore
import MapKit
import SwiftUI

/// Every upcoming event that has a findable place, on one map, drawn like the iPhone's: each pin is
/// the flyer's photo, and pins that would overlap at the current zoom share one numbered circle,
/// which splits apart as you zoom in. Clicking a pin lists its events.
struct EventsMap: View {
    @ObservedObject var engine: FlyersEngine
    let thumbnail: (FlyerEvent) -> NSImage?
    let onOpen: (UUID) -> Void

    private var located: [FlyerEvent] { EventPins.located(engine, today: today) }
    private var placesWithEvents: [MapPlace] { EventPins.places(of: located, found: places) }
    private var pins: [MapPin] { EventPins.pins(placesWithEvents, in: viewport, today: today) }

    @State private var places: [UUID: FoundPlace] = [:]
    /// The open pin, by the events in it, so it stays open while grouping changes.
    @State private var selectedEvents: Set<UUID> = []
    /// When a pin was last clicked, so the same click reaching the map doesn't close it again.
    @State private var lastPinTap = Date.distantPast
    @State private var isSearching = false
    @State private var position = MapCameraPosition.automatic
    @State private var viewport: MapGrouping.Viewport?
    @State private var mapSize = CGSize.zero
    /// Asks once to show where you are. Kept here so the request isn't dropped.
    @State private var locationManager = CLLocationManager()
    @State private var userLocation: CLLocation?
    /// Where you were looking, kept across opening events, switching lists and relaunching.
    @AppStorage("map.region") private var savedRegion = ""
    private let today = Day.today

    var body: some View {
        let pins = pins
        Map(position: $position) {
            // How sure the Mac is of where you are, as a soft blue circle under everything.
            if let userLocation, userLocation.horizontalAccuracy > 0 {
                MapCircle(center: userLocation.coordinate, radius: userLocation.horizontalAccuracy)
                    .foregroundStyle(.blue.opacity(0.12))
                    .stroke(.blue.opacity(0.3), lineWidth: 1)
            }
            ForEach(pins) { pin in
                Annotation(pin.title, coordinate: pin.coordinate, anchor: .bottom) {
                    EventPin(
                        title: pin.title,
                        image: thumbnail(engine.eventWithOldestPhoto(pin.events) ?? pin.events[0]),
                        count: pin.events.count,
                        isHearted: pin.events.contains(where: \.isHearted),
                        isSelected: isSelected(pin)
                    ) {
                        lastPinTap = Date()
                        selectedEvents = isSelected(pin) ? [] : Set(pin.events.map(\.id))
                    }
                }
                // The pin draws its own name, under its point.
                .annotationTitles(.hidden)
            }
            // Anchored to the map like the events, so it moves with it exactly.
            if let userLocation {
                Annotation("My Location", coordinate: userLocation.coordinate) { YouAreHere() }
                    .annotationTitles(.hidden)
            }
        }
        // No built-in compass or zoom buttons, as on the iPhone. Scroll or pinch to zoom.
        .mapControls {}
        // The map never sets the pointer itself, so one left over from the sidebar's edge, like the
        // resize arrows, would stay until the next click. Coming onto the map resets it.
        .onHover { inside in if inside { NSCursor.arrow.set() } }
        // Clicking anywhere else on the map closes an open pin's card.
        .onTapGesture {
            guard !selectedEvents.isEmpty else { return }
            DispatchQueue.main.async {
                if Date().timeIntervalSince(lastPinTap) > 0.3 {
                    withAnimation(.snappy) { selectedEvents = [] }
                }
            }
        }
        .onGeometryChange(for: CGSize.self, of: \.size) { mapSize = $0 }
        .onMapCameraChange(frequency: .onEnd) { context in
            savedRegion = MapLook.encode(context.region)
            viewport = EventPins.viewport(context.region, size: mapSize)
        }
        .onAppear {
            if locationManager.authorizationStatus == .notDetermined { locationManager.requestWhenInUseAuthorization() }
            // Back from an event, or another list, the map is where you left it.
            if let region = MapLook.decode(savedRegion) { position = .region(region) }
        }
        // Where you are when the map opens, and again every 10 minutes while it's open.
        .task {
            while !Task.isCancelled {
                if let location = await YouAreHere.currentLocation() { userLocation = location }
                try? await Task.sleep(for: .seconds(600))
            }
        }
        .overlay(alignment: .top) {
            if isSearching {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text("Finding places").font(.callout).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassSurface(in: Capsule())
                .padding(12)
            }
        }
        .overlay(alignment: .bottom) {
            if let pin = pins.first(where: isSelected) {
                pinCard(pin).padding(16).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            Button(action: centerOnYou) {
                Image(systemName: "location.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassSurface(in: Circle())
            .help("Show my location")
            .accessibilityLabel("Show My Location")
            .padding(16)
        }
        .animation(.snappy, value: selectedEvents)
        // Fits every place the first time, before you've looked anywhere yourself.
        .onChange(of: placesWithEvents.map(\.id), initial: true) {
            guard savedRegion.isEmpty,
                  let region = MKCoordinateRegion.fitting(placesWithEvents.map(\.place.coordinate)) else { return }
            position = .region(region)
        }
        // Searches again when an event's location is edited, not only when events come and go.
        .task(id: located.map { "\($0.id)|\($0.location ?? "")" }) {
            await EventPins.findPlaces(for: located, engine: engine, places: $places, isSearching: $isSearching)
        }
    }

    /// Moves the map to you, keeping the zoom, without following you around afterwards.
    private func centerOnYou() {
        guard let userLocation else {
            if locationManager.authorizationStatus == .notDetermined { locationManager.requestWhenInUseAuthorization() }
            return
        }
        withAnimation(.snappy) {
            position = .region(EventPins.region(around: userLocation, keeping: viewport))
        }
    }

    /// A pin is open when it holds the events last clicked, even if zooming regrouped them.
    private func isSelected(_ pin: MapPin) -> Bool { pin.holds(selectedEvents) }

    private func pinCard(_ pin: MapPin) -> some View {
        GlassCard(padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text(pin.listTitle)
                    .font(.headline)
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(pin.events) { event in
                            Button { onOpen(event.id) } label: {
                                RowLabel(
                                    title: event.name,
                                    subtitle: EventFormat.summary(event, day: event.nextDay(onOrAfter: today)),
                                    detail: nil,
                                    thumbnail: thumbnail(event),
                                    repeats: event.rrule != nil,
                                    status: nil,
                                    isHearted: event.isHearted
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 200)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: 420)
    }
}
