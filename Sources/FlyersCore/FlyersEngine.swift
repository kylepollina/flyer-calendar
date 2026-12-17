import Combine
import CoreGraphics
import Foundation

/// The app's state and every action on it. Photos, the API and Calendar are all behind protocols,
/// so these rules run in tests with no permissions.
///
/// This file holds the state; the actions are in extensions by topic: `+Scanning` (finding and
/// reading flyers), `+Photos` (Flyers' copies and your library), `+Events` (events and Calendar)
/// and `+Sync` (what iCloud sync needs, and saving).
@MainActor
public final class FlyersEngine: ObservableObject {
    /// Changed only through the engine, including the sync code in Sync.swift.
    @Published public internal(set) var document: AppDocument
    @Published public internal(set) var isScanning = false
    @Published public internal(set) var scanProgress: String?
    @Published public internal(set) var isStopping = false
    /// A problem that needs you, such as a rejected key.
    @Published public internal(set) var alertMessage: String?
    /// What the last drop found, until you dismiss it.
    @Published public internal(set) var dropSummary: String?
    /// Drops waiting for the scan running now. Each starts when the one before it is done.
    @Published public internal(set) var queuedDrops = 0
    /// Drops and anything else waiting for the current scan to end.
    var scanWaiters: [CheckedContinuation<Void, Never>] = []
    /// The events the last delete removed, for Undo.
    @Published public internal(set) var lastDeletedIDs: [UUID] = []

    public let store: DocumentStore
    public let calendar: CalendarSyncing
    /// This copy of the app, so syncing devices know which one found each event.
    public let deviceID: String
    /// Connects to iCloud when sync is on. Nil keeps everything on this device.
    public weak var sync: SyncConnection?
    /// True while records from other devices are applied. The connection is busy with its ledger
    /// then, so saves don't tell it about changes. It asks for them once the apply is done.
    var isApplyingSync = false
    let photos: PhotoSource
    /// What reads flyers: Apple Intelligence or Claude. The app switches it when you choose.
    public var extractor: EventExtracting
    let apiKey: () -> String?
    let maxAttempts = 3

    public init(
        store: DocumentStore, photos: PhotoSource, extractor: EventExtracting,
        calendar: CalendarSyncing, apiKey: @escaping () -> String?, document: AppDocument? = nil,
        deviceID: String? = nil
    ) {
        self.store = store
        self.deviceID = deviceID ?? store.deviceID()
        self.photos = photos
        self.extractor = extractor
        self.calendar = calendar
        self.apiKey = apiKey
        self.document = document ?? store.load()
        // Events deleted before deletion dates were kept start their 30 days now.
        for index in self.document.events.indices where self.document.events[index].isHidden && self.document.events[index].deletedAt == nil {
            self.document.events[index].deletedAt = Date()
        }
    }

    /// The key to pass the reader, or nil when it needs one and there isn't one.
    func readingKey() -> String? {
        // A reader that doesn't need a key still gets it, to fall back on.
        guard extractor.needsAPIKey else { return apiKey() ?? "" }
        guard let key = apiKey(), !key.isEmpty else { return nil }
        return key
    }

    /// How long deleted events stay in the Past list to be restored.
    public static let deletedKeptFor: TimeInterval = 30 * 24 * 60 * 60

    // MARK: Lookups

    public var visibleEvents: [FlyerEvent] { document.events.filter { !$0.isHidden } }
    public func flyer(id: UUID) -> Flyer? { document.flyers.first { $0.id == id } }
    public func event(id: UUID) -> FlyerEvent? { document.events.first { $0.id == id } }

    public var spendThisMonth: Double { document.spend[FlyersEngine.monthKey(.today)] ?? 0 }

    public static func monthKey(_ day: Day) -> String { String(day.iso.prefix(7)) }

    public func updateSettings(_ change: (inout AppSettings) -> Void) {
        change(&document.settings)
        persist()
    }

    public func clearAlert() { alertMessage = nil }

    /// Reads flyers the way this device's settings say.
    public func useChosenReader() {
        extractor = FlyerReader(choice: document.settings.reader ?? .automatic)
    }

    /// Changes what reads flyers on this device.
    public func chooseReader(_ choice: FlyerReader.Choice) {
        updateSettings { $0.reader = choice }
        useChosenReader()
    }

    /// The reader's choice, when it's the app's own reader.
    public var readerChoice: FlyerReader.Choice { document.settings.reader ?? .automatic }

    /// Whether flyers can be read on this device now.
    public func canRead(hasAPIKey: Bool) -> Bool {
        (extractor as? FlyerReader)?.canRead(hasAPIKey: hasAPIKey) ?? hasAPIKey
    }

    /// iCloud Photos' cross-device IDs for the photos in the current scan, by local ID.
    var cloudIDs: [String: String] = [:]
}
