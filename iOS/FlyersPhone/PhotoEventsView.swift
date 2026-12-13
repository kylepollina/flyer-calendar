import FlyersCore
import SwiftUI
import UIKit

/// Every event read from one photo, under the photo itself. Swipe one to delete it.
struct PhotoEventsView: View {
    @ObservedObject var model: PhoneModel
    @ObservedObject var engine: FlyersEngine
    let flyerID: UUID
    /// The event you came from.
    let currentID: UUID
    @State private var isViewingPhoto = false

    var body: some View {
        let events = EventList.fromFlyer(flyerID, in: engine.document.events, today: .today)
        let flyer = engine.flyer(id: flyerID)
        let thumbnail = model.thumbnail(flyer)
        List {
            if let thumbnail {
                Button { isViewingPhoto = true } label: {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 220, maxHeight: 270)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.2))
                        }
                        .shadow(color: .black.opacity(0.3), radius: 20, y: 10)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("View the full photo")
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            Section {
                ForEach(events) { event in
                    NavigationLink(value: PhoneRoute.event(event.id)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(event.name).fontWeight(event.id == currentID ? .semibold : .regular)
                            Text(event.recurrence.map(EventFormat.repeats) ?? EventFormat.summary(event, day: nil))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button("Delete", systemImage: "trash", role: .destructive) { model.requestDelete([event.id]) }
                    }
                }
            } footer: {
                if !events.isEmpty {
                    Text("Swipe an event to delete it. Deleted events wait under Past, where you can restore them.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background { FlyerBackdrop(image: thumbnail) }
        .navigationTitle("From This Photo")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if events.isEmpty {
                ContentUnavailableView("No events left", systemImage: "photo", description: Text("Every event from this photo was deleted."))
            }
        }
        .fullScreenCover(isPresented: $isViewingPhoto) {
            PhotoPager(sources: model.photoSources(flyer), placeholder: thumbnail) { isViewingPhoto = false }
        }
    }
}
