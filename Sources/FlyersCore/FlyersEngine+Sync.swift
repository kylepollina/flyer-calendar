import Foundation

// What iCloud sync needs from the engine, and saving.
extension FlyersEngine {
    /// Saves what a sync brought in, then adds anything now waiting for this device's calendar.
    func saveFromSync() {
        persist()
        flushQueue()
    }

    /// Changes settings without counting it as a change to send back.
    func updateSettingsFromSync(_ change: (inout AppSettings) -> Void) {
        change(&document.settings)
    }

    func photosCloudIDs(for localIDs: [String]) -> [String: String] {
        photos.cloudIDs(forLocal: localIDs.filter { !$0.hasPrefix("cloud:") && $0 != "demo" && !$0.hasPrefix("dropped:") })
    }

    func photosLocalIDs(for cloudIDs: [String]) -> [String: String] {
        photos.localIDs(forCloud: Array(Set(cloudIDs)))
    }

    /// Events from before sync have no owner, which every device would read as its own. The
    /// device that already has them, when it starts syncing, makes them its own before sending.
    public func claimUnownedEvents() {
        guard document.events.contains(where: { $0.ownerDevice == nil }) else { return }
        for index in document.events.indices where document.events[index].ownerDevice == nil {
            document.events[index].ownerDevice = deviceID
        }
        persist()
    }

    /// Photos read before sync were recorded without their iCloud Photos ID, which is how other
    /// devices know not to read them again. Fills it in for the ones still in Photos.
    public func fillPhotoCloudIDs() {
        let missing = document.photos.filter { $0.value.cloudID == nil && !$0.key.hasPrefix("cloud:") }.map(\.key)
        guard !missing.isEmpty else { return }
        let found = photosCloudIDs(for: missing)
        guard !found.isEmpty else { return }
        for (id, cloudID) in found { document.photos[id]?.cloudID = cloudID }
        persist()
    }

    /// Whether this device adds the event to Calendar and watches Calendar for it.
    public func isOwnedHere(_ event: FlyerEvent) -> Bool {
        event.ownerDevice == nil || event.ownerDevice == deviceID
    }

    /// The event's Calendar entry on this device. One another device added is found by its
    /// cross-device ID, since Calendar gives it a different item ID here.
    func calendarItemID(for event: FlyerEvent) -> String? {
        event.calendarItemID ?? event.calendarExternalID.flatMap { calendar.itemID(externalID: $0) }
    }

    func change(_ id: UUID, _ apply: (inout FlyerEvent) -> Void) {
        guard let index = document.events.firstIndex(where: { $0.id == id }) else { return }
        apply(&document.events[index])
    }

    func persist() {
        do {
            try store.save(document)
        } catch {
            alertMessage = "Couldn't save your library: \(error.localizedDescription)"
        }
        if !isApplyingSync { sync?.changed() }
    }
}
