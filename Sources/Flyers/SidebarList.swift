import AppKit
import FlyersCore
import SwiftUI

extension ListTab {
    /// The event at the top of this list, which is selected when you switch to it.
    func firstEventID(in events: [FlyerEvent], today: Day) -> UUID? {
        switch self {
        case .upcoming: return EventList.upcoming(events, today: today).first?.rows.first?.id
        case .past: return EventList.past(events, today: today).first?.id
        }
    }
}

/// The sidebar's list: search results while you're searching, otherwise Upcoming or Past, with
/// Recently Deleted at the end of Past.
struct SidebarList: View {
    @ObservedObject var engine: FlyersEngine
    let tab: ListTab
    let searchText: String
    @Binding var selection: UUID?
    let thumbnail: (Flyer?) -> NSImage?
    /// Asks before deleting.
    let onDelete: ([UUID]) -> Void

    private var today: Day { .today }

    var body: some View {
        if !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
            searchResults
        } else {
            switch tab {
            case .upcoming: upcoming
            case .past: past
            }
        }
    }

    /// Matching events from both lists, upcoming first, as on the iPhone.
    @ViewBuilder private var searchResults: some View {
        let results = EventList.search(searchText, in: engine.document.events, today: today)
        if results.isEmpty {
            EmptyList(symbol: "magnifyingglass", title: "No results", message: "No events match “\(searchText)”.")
        } else {
            list {
                if !results.upcoming.isEmpty {
                    Section("Upcoming") { ForEach(results.upcoming) { eventRow($0.event, day: $0.next) } }
                }
                if !results.past.isEmpty {
                    Section("Past") { ForEach(results.past) { eventRow($0, day: $0.startDay) } }
                }
            }
        }
    }

    @ViewBuilder private var upcoming: some View {
        let sections = EventList.upcoming(engine.document.events, today: today)
        if sections.isEmpty {
            EmptyList(symbol: "calendar", title: "No upcoming events", message: "Photograph a flyer and it'll show up here after the next scan.")
        } else {
            list {
                ForEach(sections) { section in
                    Section(section.title) {
                        ForEach(section.rows) { row in eventRow(row.event, day: row.next) }
                    }
                }
            }
        }
    }

    @ViewBuilder private var past: some View {
        let events = EventList.past(engine.document.events, today: today)
        let hidden = engine.hiddenEvents
        if events.isEmpty && hidden.isEmpty {
            EmptyList(symbol: "clock", title: "No past events", message: "Events move here once they've finished.")
        } else {
            list {
                ForEach(events) { eventRow($0, day: $0.startDay) }
                // Deleted events stay in the library, so a rescan can't bring them back. Here
                // you can bring them back yourself. The section stays in place even when empty,
                // so a restored event slides out of it instead of the list jumping.
                Section {
                    ForEach(hidden) { hiddenRow($0) }
                } header: {
                    if !hidden.isEmpty { Text("Recently Deleted") }
                }
            }
            .animation(.snappy, value: hidden.map(\.id))
        }
    }

    /// Every list in the sidebar looks and deletes the same way.
    private func list<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        List(selection: $selection, content: content)
            .listStyle(.sidebar)
            .onDeleteCommand(perform: deleteSelection)
    }

    private func eventRow(_ event: FlyerEvent, day: Day?) -> some View {
        RowLabel(
            title: event.name,
            subtitle: EventFormat.summary(event, day: day),
            detail: event.location,
            thumbnail: thumbnail(engine.flyer(id: event.flyerID)),
            repeats: event.rrule != nil,
            status: RowStatus(event.state),
            isHearted: event.isHearted
        )
        .tag(event.id)
        // A soft green wash on events you haven't opened yet, like unread messages.
        .listRowBackground(
            event.isUnseen
                ? RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.green.opacity(0.14)).padding(.horizontal, 6)
                : nil
        )
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) { onDelete([event.id]) } label: { Label("Delete", systemImage: "trash") }
        }
        // Swipe right to heart it, as on the iPhone.
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button { engine.toggleHeart(event.id) } label: {
                Label(event.isHearted ? "Unheart" : "Heart", systemImage: event.isHearted ? "heart.slash" : "heart.fill")
            }
            .tint(.pink)
        }
        .contextMenu {
            Button(event.isHearted ? "Unheart" : "Heart") { engine.toggleHeart(event.id) }
            if event.state == .available || event.state == .needsReview {
                Button("Add to Calendar") { engine.addToCalendar(event.id) }
            }
            Button("Delete", role: .destructive) { onDelete([event.id]) }
        }
    }

    private func hiddenRow(_ event: FlyerEvent) -> some View {
        RowLabel(
            title: event.name,
            subtitle: EventFormat.summary(event, day: event.startDay),
            detail: event.state == .removedInCalendar ? "Removed in Calendar" : "Deleted in Flyers",
            thumbnail: thumbnail(engine.flyer(id: event.flyerID)),
            repeats: event.rrule != nil,
            status: nil
        )
        .opacity(0.6)
        // Click to open its page, which has Restore. Or swipe left, or Control-click.
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button { engine.restoreAfterSwipe(event.id) } label: { Label("Restore", systemImage: "arrow.uturn.backward") }
                .tint(.blue)
        }
        .contextMenu {
            Button("Restore") { engine.restore([event.id]) }
        }
    }

    private func deleteSelection() {
        guard let selection, let event = engine.event(id: selection), !event.isHidden else { return }
        onDelete([selection])
    }
}
