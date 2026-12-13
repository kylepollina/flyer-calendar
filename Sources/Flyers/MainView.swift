import AppKit
import FlyersCore
import SwiftUI

/// The main window: the event lists in a sidebar, and the chosen event, the map, or Settings beside
/// them. Only one of those shows at a time; the rules for switching are in `keepingOneDetail`.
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
        keepingOneDetail(window)
            .onAppear(perform: windowOpened)
            .onDisappear { NSApp.setActivationPolicy(.accessory) }
            .onChange(of: model.showsSetup) {
                // Setup just finished, so this is the first look at the main window.
                if !model.showsSetup { model.showTourIfNew() }
            }
            .onChange(of: model.eventToReveal) {
                guard let id = model.eventToReveal else { return }
                model.eventToReveal = nil
                reveal(id)
            }
            .onOpenURL(perform: openLink)
            .sheet(isPresented: Binding(get: { model.isShowingTour }, set: { if !$0 { model.tourClosed() } })) {
                TourView { model.tourClosed() }
            }
            .confirmingDelete($pendingDelete, engine: engine, perform: performDelete)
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
    }

    @ViewBuilder private var window: some View {
        if model.showsSetup {
            SetupView(model: model, engine: engine)
        } else {
            NavigationSplitView {
                sidebar
                    .navigationSplitViewColumnWidth(min: 300, ideal: 350, max: 460)
                    .toolbar { toolbar }
            } detail: {
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .bottom) { NoticeStack(engine: engine, linkMessage: $linkMessage) }
            }
            .background { keyboardShortcuts }
            .onDrop(of: DropLoader.types, isTargeted: $isDropTargeted, perform: scanDrop)
            .overlay {
                if isDropTargeted { DropTargetOverlay().transition(.opacity) }
            }
            .animation(.easeOut(duration: 0.12), value: isDropTargeted)
            .overlay {
                if let item = photoViewer {
                    PhotoViewer(item: item) { photoViewer = nil }.transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.15), value: photoViewer?.id)
        }
    }

    /// In the window's toolbar over the sidebar, Settings and Scan now share one piece of glass.
    private var toolbar: some ToolbarContent {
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

    /// ⌘1 and ⌘2 switch lists, and ⌘F goes to the search field, as in other Mac apps. A segmented
    /// control can't hold shortcuts itself, so they're invisible buttons.
    private var keyboardShortcuts: some View {
        Group {
            ForEach(Array(ListTab.allCases.enumerated()), id: \.element) { index, item in
                Button(item.rawValue) { showList(item) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
            Button("Search") { isSearchFocused = true }
                .keyboardShortcut("f")
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    // MARK: Navigation

    /// One thing shows beside the sidebar at a time: an event, the map, or Settings. Choosing one
    /// clears the others, wherever it was chosen from (the menu bar opens Settings, for one).
    private func keepingOneDetail(_ content: some View) -> some View {
        content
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
    }

    private func windowOpened() {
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

    private func firstRowID(in tab: ListTab) -> UUID? {
        tab.firstEventID(in: engine.document.events, today: today)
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

    // MARK: Sidebar

    /// Like the iPhone: the list switch floats at the bottom, where it's easy to reach. Settings is
    /// in the toolbar above, and the last scan sits at the top of the list.
    private var sidebar: some View {
        SidebarList(
            engine: engine, tab: tab, searchText: searchText, selection: $selection,
            thumbnail: model.thumbnail, onDelete: delete
        )
        .searchable(text: $searchText, placement: .sidebar, prompt: "Search events")
        .searchFocused($isSearchFocused)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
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

    // MARK: Deleting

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

    // MARK: Photos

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
        photoViewer = PhotoViewerItem(assetIDs: PhotoRef.all(for: flyer, store: engine.store), thumbnail: model.thumbnail(flyer))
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
            EventsMap(engine: engine, thumbnail: { model.thumbnail(engine.flyer(id: $0.flyerID)) }) { reveal($0) }
        } else if let flyerID = photoEventsFlyerID {
            PhotoEventsPage(
                engine: engine, flyerID: flyerID, currentID: selection,
                thumbnail: model.thumbnail(engine.flyer(id: flyerID)),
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
                engine: engine, event: event, thumbnail: model.thumbnail(engine.flyer(id: event.flyerID)),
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
