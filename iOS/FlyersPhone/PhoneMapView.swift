import CoreLocation
import FlyersCore
import MapKit
import SwiftUI

/// Upcoming events with a findable place, on a map with you on it. Each pin is the flyer's photo
/// with the event's name under it. Pins that would overlap at the current zoom share one, which
/// splits apart as you zoom in. Tapping a pin lists its events.
struct PhoneMapView: View {
    @ObservedObject var model: PhoneModel
    @ObservedObject var engine: FlyersEngine
    /// Events opened from the map, which open within the map's tab.
    @State private var path: [PhoneRoute] = []

    private var located: [FlyerEvent] { EventPins.located(engine, today: today) }
    private var placesWithEvents: [MapPlace] { EventPins.places(of: located, found: places) }
    private var pins: [MapPin] { EventPins.pins(placesWithEvents, in: viewport, today: today) }

    @State private var places: [UUID: FoundPlace] = [:]
    /// The open pin, by the events in it, so it stays open while grouping changes.
    @State private var selectedEvents: Set<UUID> = []
    /// When a pin was last tapped, so the same tap reaching the map doesn't close it again.
    @State private var lastPinTap = Date.distantPast
    @State private var isSearching = false
    @State private var position = MapCameraPosition.automatic
    @State private var viewport: MapGrouping.Viewport?
    @State private var mapSize = CGSize.zero
    /// Asks once to show where you are. Kept here so the request isn't dropped.
    @State private var locationManager = CLLocationManager()
    /// Where you are, kept current while the map is open.
    @State private var userLocation: CLLocation?
    /// Where you were looking, kept across opening an event, switching tabs and relaunching.
    @AppStorage("map.region") private var savedRegion = ""
    private let today = Day.today

    var body: some View {
        let pins = pins
        NavigationStack(path: $path) {
            Map(position: $position) {
                // How sure the phone is of where you are, as a soft blue circle under everything.
                if let userLocation, userLocation.horizontalAccuracy > 0 {
                    MapCircle(center: userLocation.coordinate, radius: userLocation.horizontalAccuracy)
                        .foregroundStyle(.blue.opacity(0.12))
                        .stroke(.blue.opacity(0.3), lineWidth: 1)
                }
                ForEach(pins) { pin in
                    Annotation(pin.title, coordinate: pin.coordinate, anchor: .bottom) {
                        EventPin(
                            title: pin.title,
                            image: model.thumbnail(engine.flyer(id: (engine.eventWithOldestPhoto(pin.events) ?? pin.events[0]).flyerID)),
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
            // No built-in controls: pinch to zoom, and the location button stands alone.
            .mapControls {}
            // Tapping anywhere else on the map closes an open pin's card. A tap on a pin can reach
            // the map too, so this waits a moment and leaves it be if a pin just took it.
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
            .overlay(alignment: .top) {
                if isSearching {
                    ProgressView()
                        .padding(10)
                        .glassSurface(in: Circle())
                        .padding(.top, 8)
                }
            }
            .onAppear {
                if locationManager.authorizationStatus == .notDetermined {
                    locationManager.requestWhenInUseAuthorization()
                }
                // Back from an event, or another tab, the map is where you left it.
                if let region = MapLook.decode(savedRegion) { position = .region(region) }
            }
            // Where you are when the map opens, and again every 10 minutes while it's open.
            .task {
                while !Task.isCancelled {
                    if let location = await YouAreHere.currentLocation() { userLocation = location }
                    try? await Task.sleep(for: .seconds(600))
                }
            }
            // The location button sits at the right edge just above the Map button in the tab bar,
            // where your thumb already is, with an open pin's card under it.
            // Over the map rather than an inset, so the map's own bottom edge, and the Apple Maps
            // logo MapKit pins to it, stay down by the tab bar instead of floating above these.
            .overlay(alignment: .bottom) {
                VStack(alignment: .trailing, spacing: 10) {
                    // Centered over the tab bar's round Camera button: it's about 61 points across
                    // with 22 points to the screen's edge, so its center is 52 points in. A 52-point
                    // button 26 points in shares that center line.
                    Button(action: centerOnYou) {
                        Image(systemName: "location.fill")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 52, height: 52)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .glassSurface(in: Circle())
                    .accessibilityLabel("Show My Location")
                    .padding(.trailing, 26)
                    .padding(.bottom, 14)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .sheet(isPresented: Binding(
                get: { pins.contains(where: isSelected) },
                set: { if !$0 { selectedEvents = [] } }
            )) {
                if let pin = pins.first(where: isSelected) { pinSheet(pin) }
            }
            .navigationTitle("Map")
            .navigationBarTitleDisplayMode(.inline)
            .phoneRoutes(model: model, engine: engine)
            // Fits every pin the first time, before you've looked anywhere yourself.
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

    /// A pin is open when it holds the events last tapped, even if zooming regrouped them.
    private func isSelected(_ pin: MapPin) -> Bool { pin.holds(selectedEvents) }

    /// A pin's events, in a sheet that opens low so the map stays in view, drags up to three
    /// quarters of the screen, and drags down to close.
    private func pinSheet(_ pin: MapPin) -> some View {
        NavigationStack {
            List(pin.events) { event in
                Button {
                    // Closes the sheet, then opens the event in the map's own stack.
                    selectedEvents = []
                    path.append(.event(event.id))
                } label: {
                    EventRow(
                        event: event, day: event.nextDay(onOrAfter: today),
                        thumbnail: model.thumbnail(engine.flyer(id: event.flyerID))
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(event.isUnseen ? Color.green.opacity(0.14) : nil)
            }
            .navigationTitle(pin.listTitle)
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.fraction(0.32), .fraction(0.75)])
        .presentationDragIndicator(.visible)
        // The map stays usable behind the low sheet, so you can pan, or tap it to close the sheet.
        .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.32)))
    }
}
