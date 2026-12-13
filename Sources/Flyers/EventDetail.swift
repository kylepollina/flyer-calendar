import AppKit
import CoreLocation
import FlyersCore
import SwiftUI

struct EventDetail: View {
    @ObservedObject var engine: FlyersEngine
    let event: FlyerEvent
    let thumbnail: NSImage?
    let onViewPhoto: () -> Void
    let onShowPhotoEvents: () -> Void
    let onDelete: ([UUID]) -> Void
    @State private var isEditing = false

    /// Every event that came from the same photo, this one included.
    private var fromSamePhoto: [FlyerEvent] {
        EventList.fromFlyer(event.flyerID, in: engine.document.events, today: .today)
    }
    @State private var pendingLink: URL?

    private var flyer: Flyer? { engine.flyer(id: event.flyerID) }

    var body: some View {
        DetailPage(thumbnail: thumbnail) {
            header
            if !event.problems.isEmpty {
                GlassCard(tint: .orange.opacity(0.25)) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(event.problems, id: \.self) { problem in
                            Label(problem, systemImage: "exclamationmark.triangle.fill")
                                .symbolRenderingMode(.multicolor)
                        }
                    }
                }
            }
            actions
            facts
            if let details = event.details {
                GlassCard {
                    Text(details).textSelection(.enabled)
                }
            }
            if fromSamePhoto.count > 1 { samePhotoCard }
        }
        .sheet(isPresented: $isEditing) { EditEventSheet(engine: engine, event: event) }
        // Starts loading the original now, so it's ready when you open the photo.
        .task(id: event.flyerID) {
            if let flyer, let first = PhotoRef.all(for: flyer, store: engine.store).first {
                PhotoCache.shared.prefetch([first])
            }
        }
        // Flyers can link anywhere, so show the whole address before opening it.
        .confirmationDialog(
            "Open this link?",
            isPresented: Binding(get: { pendingLink != nil }, set: { if !$0 { pendingLink = nil } }),
            presenting: pendingLink
        ) { url in
            Button("Open in browser") { NSWorkspace.shared.open(url) }
            Button("Cancel", role: .cancel) {}
        } message: { url in
            Text(url.absoluteString)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 20) {
            if let thumbnail {
                Button(action: onViewPhoto) { FlyerPoster(image: thumbnail) }
                    .buttonStyle(.plain)
                    .help("View the full photo")
                    .accessibilityLabel("View the full photo")
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(event.name)
                    .font(.system(.title, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Text(EventFormat.full(event))
                    .font(.title3)
                    .foregroundStyle(.primary.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Label(statusText, systemImage: statusSymbol)
                    .font(.callout)
                    .foregroundStyle(event.state == .onCalendar ? AnyShapeStyle(.green) : AnyShapeStyle(.primary.opacity(0.8)))
                    .padding(.top, 2)
            }
            .padding(.top, 4)
        }
    }

    private var actions: some View {
        GlassGroup {
            HStack(spacing: 8) {
                if event.isHidden {
                    // A deleted event's page only offers to bring it back.
                    Button { engine.restore([event.id]) } label: {
                        Label("Restore", systemImage: "arrow.uturn.backward")
                    }
                    .glassButton(prominent: true)
                    .help(event.state == .removedInCalendar
                        ? "Bring it back to Flyers. Use Add to Calendar if it's no longer on your calendar."
                        : "Bring it back, and onto your calendar if it was there")
                    Button(action: onViewPhoto) {
                        Label("View photo", systemImage: "photo").labelStyle(.iconOnly)
                    }
                    .glassButton()
                    .help("View the full photo")
                } else {
                    liveActions
                }
            }
            .controlSize(.large)
        }
    }

    /// Everything you can do with an event that isn't deleted.
    @ViewBuilder private var liveActions: some View {
                if event.state == .needsReview || event.state == .available {
                    Button { engine.addToCalendar(event.id) } label: {
                        Label("Add to Calendar", systemImage: "calendar.badge.plus")
                    }
                    .glassButton(prominent: true)
                }
                if event.state == .onCalendar {
                    Button { engine.removeFromCalendar(event.id) } label: {
                        Label("Remove from Calendar", systemImage: "calendar.badge.minus")
                    }
                    .glassButton()
                }
                Button { engine.toggleHeart(event.id) } label: {
                    Label(event.isHearted ? "Unheart" : "Heart", systemImage: event.isHearted ? "heart.fill" : "heart")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.pink)
                        .contentTransition(.symbolEffect(.replace))
                }
                .glassButton()
                .keyboardShortcut("l")
                .help(event.isHearted ? "Unheart (⌘L)" : "Heart, to mark it as one you're interested in (⌘L)")
                Button { isEditing = true } label: {
                    Label("Edit", systemImage: "pencil").labelStyle(.iconOnly)
                }
                .glassButton()
                .keyboardShortcut("e")
                .help("Edit (⌘E)")
                Button(action: onViewPhoto) {
                    Label("View photo", systemImage: "photo").labelStyle(.iconOnly)
                }
                .glassButton()
                .help("View the full photo")
                if let flyer, flyer.mayBeInLibrary, flyer.assetID != "demo" {
                    Button { Task { await engine.removeFromLibrary(flyerID: flyer.id) } } label: {
                        Label("Remove Photo from Photos", systemImage: "photo.badge.arrow.down").labelStyle(.iconOnly)
                    }
                    .glassButton()
                    .help("Remove the photo from your Photos library. Flyers keeps a copy, and every event stays.")
                }
                Spacer(minLength: 0)
                Button(role: .destructive) { onDelete([event.id]) } label: {
                    Label("Delete", systemImage: "trash").labelStyle(.iconOnly)
                }
                .glassButton()
                .help("Delete")
    }

    @ViewBuilder private var facts: some View {
        let links = event.allLinks.compactMap { link in URL(string: link.url).map { (label: link.label, url: $0) } }
        let sponsors = event.sponsors ?? []
        if event.recurrence != nil || event.location != nil || !links.isEmpty || !sponsors.isEmpty || event.datePrinted != nil {
            GlassCard {
                VStack(alignment: .leading, spacing: 14) {
                    if let recurrence = event.recurrence {
                        FactRow(symbol: "repeat", label: "Repeats") {
                            Text(EventFormat.repeats(recurrence))
                        }
                    }
                    if let location = event.location {
                        FactRow(symbol: "mappin.and.ellipse", label: event.locationInferred ? "Where (best guess)" : "Where") {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(location).textSelection(.enabled)
                                LocationMap(location: location, near: photoCoordinate)
                            }
                        }
                    }
                    if !links.isEmpty {
                        FactRow(symbol: "link", label: links.count == 1 ? "Link" : "Links") {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(links, id: \.url) { link in
                                    let host = link.url.host() ?? link.url.absoluteString
                                    let title = links.count == 1 || link.label == "Link" ? host : "\(link.label) · \(host)"
                                    Button(title) { pendingLink = link.url }
                                        .buttonStyle(.link)
                                        .help(link.url.absoluteString)
                                }
                            }
                        }
                    }
                    if !sponsors.isEmpty {
                        FactRow(symbol: "star", label: sponsors.count == 1 ? "Sponsor" : "Sponsors") {
                            Text(sponsors.joined(separator: ", "))
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                    if let printed = event.datePrinted {
                        FactRow(symbol: "text.quote", label: "As printed") {
                            Text(printed).textSelection(.enabled)
                        }
                    }
                }
            }
        }
    }

    /// The other events read from this photo, on a page of their own where you can manage them.
    private var samePhotoCard: some View {
        Button(action: onShowPhotoEvents) {
            GlassCard {
                HStack(spacing: 12) {
                    Image(systemName: "photo.stack").foregroundStyle(.secondary).frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(fromSamePhoto.count) events from this photo").font(.headline)
                        Text(fromSamePhoto.filter { $0.id != event.id }.map(\.name).joined(separator: ", "))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
    }

    private var photoCoordinate: CLLocationCoordinate2D? { flyer?.coordinate }

    private var statusSymbol: String {
        switch event.state {
        case .onCalendar: return "checkmark.circle.fill"
        case .queued: return "clock"
        case .needsReview: return "exclamationmark.circle"
        case .deleted, .removedInCalendar: return "trash"
        default: return "calendar"
        }
    }

    private var statusText: String {
        switch event.state {
        case .onCalendar: return "On your calendar"
        case .queued: return "Waiting for a calendar"
        case .needsReview: return "Waiting for you to check it"
        case .deleted: return "Deleted. Restore it to bring it back."
        case .removedInCalendar: return "Removed in Calendar. Restore it to bring it back."
        default: return "Not on your calendar"
        }
    }
}
