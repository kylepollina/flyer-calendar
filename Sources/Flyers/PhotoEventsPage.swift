import AppKit
import FlyersCore
import SwiftUI

/// Every event read from one photo, under the photo itself. Opened from an event's page, and shown in
/// its place in the detail pane. Swipe an event, or Control-click it, to delete it.
struct PhotoEventsPage: View {
    @ObservedObject var engine: FlyersEngine
    let flyerID: UUID
    /// The event the page was opened from, if it's still there.
    let currentID: UUID?
    let thumbnail: NSImage?
    let onViewPhoto: () -> Void
    let onSelect: (UUID) -> Void
    let onBack: () -> Void
    let onDelete: ([UUID]) -> Void

    var body: some View {
        let events = EventList.fromFlyer(flyerID, in: engine.document.events, today: .today)
        List {
            VStack(alignment: .leading, spacing: 16) {
                Button(action: onBack) { Label("Back", systemImage: "chevron.left") }
                    .buttonStyle(.borderless)
                    .keyboardShortcut("[", modifiers: .command)
                HStack(alignment: .top, spacing: 20) {
                    if let thumbnail {
                        Button(action: onViewPhoto) { FlyerPoster(image: thumbnail) }
                            .buttonStyle(.plain)
                            .help("View the full photo")
                            .accessibilityLabel("View the full photo")
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("From This Photo").font(.system(.title, weight: .bold))
                        Text(events.isEmpty ? "Every event from this photo was deleted." : events.count == 1 ? "1 event" : "\(events.count) events")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 8)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)

            if !events.isEmpty {
                Section {
                    ForEach(events) { event in
                        Button { onSelect(event.id) } label: {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(event.name).fontWeight(event.id == currentID ? .semibold : .regular)
                                    Text(event.recurrence.map(EventFormat.repeats) ?? EventFormat.summary(event, day: nil))
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button("Delete", systemImage: "trash", role: .destructive) { onDelete([event.id]) }
                        }
                        .contextMenu {
                            Button("Delete", systemImage: "trash", role: .destructive) { onDelete([event.id]) }
                        }
                    }
                } footer: {
                    Text("Swipe left on an event, or Control-click it, to delete it. Deleted events wait under Past, where you can restore them.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
        .background { FlyerBackdrop(image: thumbnail) }
    }
}
