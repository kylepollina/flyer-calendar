import AppKit
import CoreLocation
import FlyersCore
import SwiftUI

struct MainView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var engine: FlyersEngine
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var tab = ListTab.upcoming
    @State private var selection: UUID?
    /// What to select once a link's tab switch has happened.
    @State private var linkedSelection: UUID?
    @State private var linkMessage: String?
    @State private var isShowingMap = false
    /// Shows every event from one photo in the detail pane, opened from an event's page.
    @State private var photoEventsFlyerID: UUID?
    @State private var photoViewer: PhotoViewerItem?
    @State private var isDropTargeted = false
    /// Flyers left with no events after a delete, waiting for you to choose whether to delete their photos.
    @State private var orphanedFlyers: [Flyer] = []
    /// Events waiting for you to confirm deleting them.
    @State private var pendingDelete: [UUID] = []
    /// Set once Settings has been opened, after which its page is kept rather than rebuilt.
    @State private var hasOpenedSettings = false
    /// What you're searching for. While it isn't empty, the sidebar lists matches from both lists.
    @State private var searchText = ""
    @FocusState private var isSearchFocused: Bool

    private var today: Day { .today }

    var body: some View {
        Group {
            if model.showsSetup {
                SetupView(model: model, engine: engine)
            } else {
                NavigationSplitView {
                    sidebar
                        .navigationSplitViewColumnWidth(min: 300, ideal: 350, max: 460)
                        // In the window's toolbar over the sidebar, Settings and Scan now share one
                        // piece of glass.
                        .toolbar {
                            ToolbarItemGroup(placement: .automatic) {
                                Toggle(isOn: Binding(
                                    get: { model.isShowingSettings },
                                    set: { showing in
                                        if showing { model.isShowingSettings = true } else { showList(tab) }
                                    }
                                )) {
                                    Label("Settings", systemImage: "gearshape")
                                        .labelStyle(.titleAndIcon)
                                        // Room between the words and the glass edge.
                                        .padding(.horizontal, 6)
                                }
                                .help("Settings (⌘,)")
                                Button {
                                    Task { await engine.scan() }
                                } label: {
                                    Label("Scan now", systemImage: "arrow.clockwise")
                                }
                                .disabled(engine.isScanning)
                                .keyboardShortcut("r")
                                .help("Check your library for new flyers (⌘R)")
                            }
                        }
                } detail: {
                    detail
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .bottom) { notices }
                }
                .background { tabShortcuts }
                .onDrop(of: DropLoader.types, isTargeted: $isDropTargeted, perform: scanDrop)
                .overlay {
                    if isDropTargeted {
                        DropTargetOverlay().transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.12), value: isDropTargeted)
                .overlay {
                    if let item = photoViewer {
                        PhotoViewer(item: item) { photoViewer = nil }
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.15), value: photoViewer?.id)
            }
        }
        .confirmationDialog(
            photoCount == 1 ? "Delete the photo too?" : "Delete the \(photoCount) photos too?",
            isPresented: Binding(get: { !orphanedFlyers.isEmpty }, set: { if !$0 { orphanedFlyers = [] } })
        ) {
            Button(photoCount == 1 ? "Delete Photo" : "Delete Photos", role: .destructive) {
                let ids = orphanedFlyers.map(\.id)
                Task { await engine.deletePhotos(of: ids) }
            }
            Button(photoCount == 1 ? "Keep Photo" : "Keep Photos", role: .cancel) {}
        } message: {
            Text(photoDeleteMessage)
        }
        .onAppear {
            // Started at login, the app stays in the menu bar unless it still needs setting up.
            if AppDelegate.launchedAtLogin && model.isSetUp {
                AppDelegate.launchedAtLogin = false
                dismissWindow(id: AppModel.mainWindowID)
                return
            }
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
            model.refreshAccess()
            if let id = model.eventToReveal {
                model.eventToReveal = nil
                reveal(id)
            } else if selection == nil && !model.isShowingSettings {
                selection = firstRowID(in: tab)
            }
            model.showTourIfNew()
        }
        .onChange(of: model.showsSetup) {
            // Setup just finished, so this is the first look at the main window.
            if !model.showsSetup { model.showTourIfNew() }
        }
        .sheet(isPresented: Binding(get: { model.isShowingTour }, set: { if !$0 { model.tourClosed() } })) {
            TourView { model.tourClosed() }
        }
        .onDisappear { NSApp.setActivationPolicy(.accessory) }
        .onChange(of: tab) {
            selection = linkedSelection ?? firstRowID(in: tab)
            linkedSelection = nil
        }
        .onChange(of: selection) {
            if selection != nil {
                photoEventsFlyerID = nil
                model.isShowingSettings = false
                isShowingMap = false
            }
        }
        .onChange(of: isShowingMap) {
            if isShowingMap {
                model.isShowingSettings = false
                selection = nil
            } else if selection == nil && !model.isShowingSettings {
                selection = firstRowID(in: tab)
            }
        }
        .onChange(of: model.isShowingSettings) {
            // Clears the row, so clicking it again leaves the settings page.
            if model.isShowingSettings {
                selection = nil
                isShowingMap = false
            }
        }
        .onChange(of: model.eventToReveal) {
            guard let id = model.eventToReveal else { return }
            model.eventToReveal = nil
            reveal(id)
        }
        .onOpenURL(perform: openLink)
        .confirmingDelete($pendingDelete, engine: engine, perform: performDelete)
    }

    /// ⌘1, ⌘2 and ⌘3 switch lists. A segmented picker can't hold shortcuts itself.
    private var tabShortcuts: some View {
        Group {
            ForEach(Array(ListTab.allCases.enumerated()), id: \.element) { index, item in
                Button(item.rawValue) { showList(item) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
            // ⌘F goes to the search field, as in other Mac apps.
            Button("Search") { isSearchFocused = true }
                .keyboardShortcut("f")
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    /// Goes to a list, leaving the settings page even if that list is already the current one.
    private func showList(_ item: ListTab) {
        model.isShowingSettings = false
        isShowingMap = false
        if item == tab {
            if selection == nil { selection = firstRowID(in: tab) }
        } else {
            tab = item
        }
    }

    private func openLink(_ url: URL) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        guard let event = engine.eventForLink(url) else {
            linkMessage = "That event isn't in Flyers anymore."
            return
        }
        linkMessage = nil
        reveal(event.id)
    }

    /// Switches to the list that holds the event and selects it.
    private func reveal(_ id: UUID) {
        guard let event = engine.event(id: id) else { return }
        isShowingMap = false
        let target: ListTab = event.isOver(today: today) ? .past : .upcoming
        if target == tab {
            selection = event.id
        } else {
            linkedSelection = event.id
            tab = target
        }
    }

    // MARK: Notices

    /// Changes whenever a notice appears or goes away, which drives the animation.
    private var noticeKey: String {
        [
            linkMessage, engine.dropSummary, engine.alertMessage, engine.scanProgress,
            engine.isPaused && !engine.isScanning ? "paused" : nil,
            engine.lastDeletedIDs.isEmpty ? nil : "\(engine.lastDeletedIDs.count)",
        ]
        .map { $0 == nil ? "-" : "+" }
        .joined()
    }

    /// Notices float over the content, so nothing jumps when one comes or goes.
    private var notices: some View {
        GlassGroup(spacing: 8) {
            VStack(spacing: 8) {
                if let linkMessage {
                    Notice(systemImage: "link", text: linkMessage, tint: .secondary) {
                        Button("Dismiss") { self.linkMessage = nil }
                    }
                }
                if let summary = engine.dropSummary {
                    Notice(systemImage: "photo.badge.checkmark", text: summary, tint: .secondary) {
                        Button("Dismiss") { engine.clearDropSummary() }
                    }
                }
                if let message = engine.alertMessage {
                    Notice(systemImage: "exclamationmark.triangle.fill", text: message, tint: .orange) {
                        Button("Dismiss") { engine.clearAlert() }
                    }
                }
                if let progress = engine.scanProgress {
                    let waiting = engine.queuedDrops
                    Notice(text: waiting == 0 ? progress : "\(progress) · \(waiting) more \(waiting == 1 ? "drop" : "drops") waiting", tint: .secondary) {
                        Button("Stop") { engine.stopScan() }.disabled(engine.isStopping)
                    }
                }
                if engine.isPaused && !engine.isScanning {
                    Notice(systemImage: "pause.circle.fill", text: "Scanning is paused", tint: .secondary) {
                        Button("Resume") { Task { await engine.scan() } }
                    }
                }
                if !engine.lastDeletedIDs.isEmpty {
                    let count = engine.lastDeletedIDs.count
                    Notice(systemImage: "trash", text: count == 1 ? "Event deleted" : "\(count) events deleted", tint: .secondary) {
                        Button("Undo") { engine.undoDelete() }
                        Button("Dismiss") { engine.dismissUndo() }
                    }
                }
            }
        }
        .frame(maxWidth: 480)
        .padding(16)
        .animation(.snappy, value: noticeKey)
    }

    // MARK: Sidebar

    /// Like the iPhone: the list switch floats at the bottom, where it's easy to reach. Settings is
    /// in the toolbar above, and the last scan sits at the top of the list.
    private var sidebar: some View {
        list
            .searchable(text: $searchText, placement: .sidebar, prompt: "Search events")
            .searchFocused($isSearchFocused)
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack(spacing: 10) {
                    if let scanStatus {
                        Text(scanStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(scanStatus)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(spacing: 10) {
                    GlassTabs(
                        items: [(ListTab.upcoming, "calendar"), (ListTab.past, "clock")],
                        selection: Binding(get: { tab }, set: showList)
                    )
                    mapButton
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
    }

    /// Beside the list switch, like the Map button beside the tab bar on iPhone. Shows every event
    /// on a map in place of the event, and lit up while it does.
    private var mapButton: some View {
        Button { isShowingMap.toggle() } label: {
            Image(systemName: isShowingMap ? "map.fill" : "map")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(isShowingMap ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
                .frame(width: 52, height: 52)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassSurface(in: Circle())
        .keyboardShortcut("m", modifiers: [.command, .shift])
        .help("Show every event on a map (⇧⌘M)")
        .accessibilityLabel("Map")
        .accessibilityAddTraits(isShowingMap ? .isSelected : [])
    }

    private var scanStatus: String? {
        guard let date = engine.document.lastScanAt else { return nil }
        let when = "Scanned \(date.formatted(.relative(presentation: .named)))"
        guard let summary = engine.document.lastScanSummary else { return when }
        return "\(when) · \(summary)"
    }

    @ViewBuilder private var list: some View {
        if !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
            searchResults
        } else {
            lists
        }
    }

    /// Matching events from both lists, upcoming first, as on the iPhone.
    @ViewBuilder private var searchResults: some View {
        let results = EventList.search(searchText, in: engine.document.events, today: today)
        if results.isEmpty {
            EmptyList(symbol: "magnifyingglass", title: "No results", message: "No events match “\(searchText)”.")
        } else {
            List(selection: $selection) {
                if !results.upcoming.isEmpty {
                    Section("Upcoming") { ForEach(results.upcoming) { eventRow($0.event, day: $0.next) } }
                }
                if !results.past.isEmpty {
                    Section("Past") { ForEach(results.past) { eventRow($0, day: $0.startDay) } }
                }
            }
            .listStyle(.sidebar)
            .onDeleteCommand(perform: deleteSelection)
        }
    }

    @ViewBuilder private var lists: some View {
        switch tab {
        case .upcoming:
            let sections = EventList.upcoming(engine.document.events, today: today)
            if sections.isEmpty {
                EmptyList(symbol: "calendar", title: "No upcoming events", message: "Photograph a flyer and it'll show up here after the next scan.")
            } else {
                List(selection: $selection) {
                    ForEach(sections) { section in
                        Section(section.title) {
                            ForEach(section.rows) { row in eventRow(row.event, day: row.next) }
                        }
                    }
                }
                .listStyle(.sidebar)
                .onDeleteCommand(perform: deleteSelection)
            }
        case .past:
            let events = EventList.past(engine.document.events, today: today)
            let hidden = engine.hiddenEvents
            if events.isEmpty && hidden.isEmpty {
                EmptyList(symbol: "clock", title: "No past events", message: "Events move here once they've finished.")
            } else {
                List(selection: $selection) {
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
                .listStyle(.sidebar)
                .onDeleteCommand(perform: deleteSelection)
            }
        }
    }

    private func firstRowID(in tab: ListTab) -> UUID? {
        switch tab {
        case .upcoming:
            return EventList.upcoming(engine.document.events, today: today).first?.rows.first?.id
        case .past:
            return EventList.past(engine.document.events, today: today).first?.id
        }
    }

    private func hiddenRow(_ event: FlyerEvent) -> some View {
        HStack(spacing: 8) {
            RowLabel(
                title: event.name,
                subtitle: EventFormat.summary(event, day: event.startDay),
                detail: event.state == .removedInCalendar ? "Removed in Calendar" : "Deleted in Flyers",
                thumbnail: thumbnail(engine.flyer(id: event.flyerID)),
                repeats: event.rrule != nil,
                status: nil
            )
            .opacity(0.6)
        }
        // Click to open its page, which has Restore. Or swipe left, or Control-click.
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button { engine.restoreAfterSwipe(event.id) } label: { Label("Restore", systemImage: "arrow.uturn.backward") }
                .tint(.blue)
        }
        .contextMenu {
            Button("Restore") { engine.restore([event.id]) }
        }
    }

    private func eventRow(_ event: FlyerEvent, day: Day?, showsThumbnail: Bool = true) -> some View {
        RowLabel(
            title: event.name,
            subtitle: EventFormat.summary(event, day: day),
            detail: event.location,
            thumbnail: thumbnail(engine.flyer(id: event.flyerID)),
            repeats: event.rrule != nil,
            status: RowStatus(event.state),
            showsThumbnail: showsThumbnail,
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
            Button(role: .destructive) { delete([event.id]) } label: { Label("Delete", systemImage: "trash") }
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
            Button("Delete", role: .destructive) { delete([event.id]) }
        }
    }

    private func thumbnail(_ flyer: Flyer?) -> NSImage? {
        guard let name = flyer?.thumbnailFile else { return nil }
        return NSImage(contentsOf: engine.store.thumbnailsDirectory.appendingPathComponent(name))
    }

    /// Every delete asks first.
    private func delete(_ ids: [UUID]) {
        pendingDelete = ids
    }

    /// When this removes the last event from a photo, offers to delete the photo too.
    private func performDelete(_ ids: [UUID]) {
        if let selection, ids.contains(selection) { self.selection = nil }
        let flyers = engine.flyersOnlyUsedBy(ids)
        engine.delete(ids)
        orphanedFlyers = flyers
    }

    private var photoCount: Int { orphanedFlyers.reduce(0) { $0 + $1.allAssetIDs.count } }

    private var photoDeleteMessage: String {
        let it = photoCount == 1 ? "it" : "them"
        let start = "No other events in Flyers come from \(it)."
        if orphanedFlyers.contains(where: \.mayBeInLibrary) {
            return start + " Photos keeps deleted photos in Recently Deleted for 30 days."
        }
        return start + " Flyers has the only copy, so \(it) can't be recovered."
    }

    /// Scans dropped images, then shows the first new event.
    private func scanDrop(_ providers: [NSItemProvider]) -> Bool {
        Task {
            let photos = await DropLoader.load(providers)
            guard !photos.isEmpty else {
                linkMessage = "Only images can be scanned."
                return
            }
            let new = await engine.scanDropped(photos)
            if let first = new.first {
                model.isShowingSettings = false
                reveal(first)
            }
        }
        return true
    }

    private func viewPhoto(of flyer: Flyer?) {
        guard let flyer else { return }
        photoViewer = PhotoViewerItem(assetIDs: PhotoRef.all(for: flyer, store: engine.store), thumbnail: thumbnail(flyer))
    }

    private func deleteSelection() {
        guard let selection, let event = engine.event(id: selection), !event.isHidden else { return }
        delete([selection])
    }

    // MARK: Detail

    /// Settings is built once, shortly after the window opens, and kept after, only shown and hidden,
    /// so opening it is instant instead of laying out the whole form each time.
    private var detail: some View {
        ZStack {
            if hasOpenedSettings || model.isShowingSettings {
                SettingsView(model: model, engine: engine, isVisible: model.isShowingSettings)
                    .opacity(model.isShowingSettings ? 1 : 0)
                    .allowsHitTesting(model.isShowingSettings)
                    .accessibilityHidden(!model.isShowingSettings)
            }
            if !model.isShowingSettings { page }
        }
        .onChange(of: model.isShowingSettings) {
            if model.isShowingSettings { hasOpenedSettings = true }
        }
        // Built quietly once the window has settled, so even the first click is instant.
        .task {
            try? await Task.sleep(for: .seconds(1))
            hasOpenedSettings = true
        }
    }

    @ViewBuilder private var page: some View {
        if isShowingMap {
            EventsMap(engine: engine, thumbnail: { thumbnail(engine.flyer(id: $0.flyerID)) }) { reveal($0) }
        } else if let flyerID = photoEventsFlyerID {
            PhotoEventsPage(
                engine: engine, flyerID: flyerID, currentID: selection,
                thumbnail: thumbnail(engine.flyer(id: flyerID)),
                onViewPhoto: { viewPhoto(of: engine.flyer(id: flyerID)) },
                onSelect: { id in
                    photoEventsFlyerID = nil
                    self.selection = id
                },
                onBack: { photoEventsFlyerID = nil },
                onDelete: delete
            )
        } else if let selection, let event = engine.event(id: selection) {
            EventDetail(
                engine: engine, event: event, thumbnail: thumbnail(engine.flyer(id: event.flyerID)),
                onViewPhoto: { viewPhoto(of: engine.flyer(id: event.flyerID)) },
                onShowPhotoEvents: { photoEventsFlyerID = event.flyerID },
                onDelete: delete
            )
            .id(event.id)
            // Opening it is reading it.
            .onAppear { engine.markSeen(event.id) }
        } else if firstRowID(in: tab) != nil {
            ContentUnavailableView("Select an event", systemImage: "photo.on.rectangle.angled")
        } else {
            // The sidebar already explains why its list is empty.
            Color.clear
        }
    }
}
