import Foundation

// Events and the calendar: adding, removing, deleting, restoring and editing, and keeping in step with Calendar.
extension FlyersEngine {
    /// Adds anything waiting. Without a calendar yet, events simply wait for one.
    public func flushQueue() {
        guard calendar.isReady else { return }
        // Another device's queued events are its to add, so they never land on Calendar twice.
        for index in document.events.indices where document.events[index].state == .queued && isOwnedHere(document.events[index]) {
            do {
                let itemID = try calendar.add(
                    document.events[index], alertMinutesBefore: document.settings.alertMinutesBefore
                )
                document.events[index].calendarItemID = itemID
                document.events[index].calendarExternalID = calendar.externalID(itemID: itemID)
                document.events[index].missingFromCalendarSince = nil
                document.events[index].state = .onCalendar
            } catch {
                document.events[index].state = .needsReview
                document.events[index].problems.append("Couldn't add this to Calendar: \(error)")
            }
        }
        persist()
    }

    /// Puts a reviewed or optional event on the calendar.
    public func addToCalendar(_ id: UUID) {
        change(id) {
            $0.state = .queued
            $0.problems.removeAll()
            $0.ownerDevice = deviceID
        }
        flushQueue()
    }

    /// Removes an event from the calendar but keeps it in the app.
    public func removeFromCalendar(_ id: UUID) {
        guard let event = event(id: id), let itemID = calendarItemID(for: event) else { return }
        try? calendar.remove(itemID: itemID)
        change(id) {
            $0.calendarItemID = nil
            $0.state = .available
        }
        persist()
    }

    /// Deleting keeps a hidden record, so a rescan of the same flyer can't bring the event back.
    public func delete(_ ids: [UUID]) {
        var removed: [UUID] = []
        for id in ids {
            guard let event = event(id: id), !event.isHidden else { continue }
            if let itemID = calendarItemID(for: event) { try? calendar.remove(itemID: itemID) }
            change(id) {
                $0.stateBeforeDelete = $0.state
                $0.state = .deleted
                $0.deletedAt = Date()
                $0.calendarItemID = nil
            }
            removed.append(id)
        }
        lastDeletedIDs = removed
        persist()
    }

    /// The flyers that deleting `ids` would leave with no events in the app, so you can be offered
    /// to delete their photos too. A flyer with other events still showing keeps its photos.
    public func flyersOnlyUsedBy(_ ids: [UUID]) -> [Flyer] {
        let deleting = Set(ids)
        let flyerIDs = Set(document.events.filter { deleting.contains($0.id) && !$0.isHidden }.map(\.flyerID))
        return document.flyers
            .filter { flyerIDs.contains($0.id) }
            .filter { flyer in
                !document.events.contains { $0.flyerID == flyer.id && !$0.isHidden && !deleting.contains($0.id) }
            }
            // Only flyers that still have a photo somewhere are worth asking about.
            .filter { $0.photoFiles != nil || $0.mayBeInLibrary }
    }

    public func undoDelete() {
        for id in lastDeletedIDs {
            change(id) {
                let previous = $0.stateBeforeDelete ?? .available
                $0.state = previous == .onCalendar ? .queued : previous
                $0.stateBeforeDelete = nil
                $0.deletedAt = nil
                if $0.state == .queued { $0.ownerDevice = deviceID }
            }
        }
        lastDeletedIDs = []
        flushQueue()
        persist()
    }

    public func dismissUndo() { lastDeletedIDs = [] }

    /// Events you deleted here or that left Calendar in the last 30 days, most recently deleted
    /// first, so they can be brought back.
    public var hiddenEvents: [FlyerEvent] { recentlyDeleted() }

    /// Older ones drop off the list. Their records stay, so a rescan or another device can't bring
    /// them back.
    public func recentlyDeleted(now: Date = Date()) -> [FlyerEvent] {
        document.events
            .filter { $0.isHidden && now.timeIntervalSince($0.deletedAt ?? now) < FlyersEngine.deletedKeptFor }
            .sorted { ($0.deletedAt ?? now) > ($1.deletedAt ?? now) }
    }

    /// The event whose photo was taken first, which stands for a group of events on the map.
    public func eventWithOldestPhoto(_ events: [FlyerEvent]) -> FlyerEvent? {
        events.min { (flyer(id: $0.flyerID)?.takenAt ?? .distantFuture) < (flyer(id: $1.flyerID)?.takenAt ?? .distantFuture) }
    }

    /// Hearts the event, or takes the heart away.
    public func toggleHeart(_ id: UUID) {
        guard let event = event(id: id) else { return }
        change(id) { $0.isFavorite = event.isHearted ? nil : true }
        persist()
    }

    /// You opened the event, so it's no longer highlighted as new.
    public func markSeen(_ id: UUID) {
        guard event(id: id)?.isUnseen == true else { return }
        change(id) { $0.isNew = nil }
        persist()
    }

    /// Restores one event from a swipe. Waits for the swipe to finish closing before the event
    /// moves out of Recently Deleted, so the two animations don't fight and swap rows around.
    public func restoreAfterSwipe(_ id: UUID) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            restore([id])
        }
    }

    /// Brings hidden events back. One deleted here goes back where it was. One that left Calendar
    /// stays off it, since it may still be there under a new ID; Add to Calendar puts it back.
    public func restore(_ ids: [UUID]) {
        for id in ids {
            change(id) {
                switch $0.state {
                case .deleted:
                    let previous = $0.stateBeforeDelete ?? .available
                    $0.state = previous == .onCalendar ? .queued : previous
                    if $0.state == .queued { $0.ownerDevice = deviceID }
                case .removedInCalendar:
                    $0.state = .available
                default:
                    return
                }
                $0.stateBeforeDelete = nil
                $0.missingFromCalendarSince = nil
                $0.deletedAt = nil
            }
        }
        flushQueue()
        persist()
    }

    /// Applies your edits here and in Calendar. Your edit counts as checking the event.
    public func edit(_ id: UUID, _ apply: (inout FlyerEvent) -> Void) {
        change(id) {
            apply(&$0)
            $0.problems.removeAll()
            $0.locationInferred = false
            $0.startUncertain = false
        }
        if let event = event(id: id), let itemID = calendarItemID(for: event) {
            do {
                try calendar.update(event, itemID: itemID)
            } catch {
                alertMessage = "Couldn't update Calendar: \(error)"
            }
        }
        persist()
    }

    /// Picks up changes you made in Calendar. Your changes there win.
    /// How long an event has to stay missing from Calendar before Flyers treats it as removed.
    /// Calendar can briefly lose track of events while iCloud syncs.
    public static let missingGracePeriod: TimeInterval = 3600

    public func reconcileWithCalendar(now: Date = Date()) {
        guard calendar.isReady else { return }
        var changed = false
        for index in document.events.indices {
            var event = document.events[index]
            // Only the owner reads Calendar's changes back, so a sync that arrives before Calendar's
            // own can't make another device undo an edit.
            guard event.state == .onCalendar, isOwnedHere(event), var itemID = event.calendarItemID else { continue }
            var snapshot = calendar.snapshot(itemID: itemID)
            // A sync can give the event a new ID. Its cross-device ID still finds it.
            if snapshot == nil, let externalID = event.calendarExternalID, let found = calendar.itemID(externalID: externalID) {
                itemID = found
                snapshot = calendar.snapshot(itemID: found)
                document.events[index].calendarItemID = found
                changed = true
            }
            guard let snapshot else {
                if let since = event.missingFromCalendarSince {
                    if now.timeIntervalSince(since) >= FlyersEngine.missingGracePeriod {
                        document.events[index].state = .removedInCalendar
                        document.events[index].deletedAt = now
                        document.events[index].calendarItemID = nil
                        document.events[index].missingFromCalendarSince = nil
                        changed = true
                    }
                } else {
                    document.events[index].missingFromCalendarSince = now
                    changed = true
                }
                continue
            }
            if event.missingFromCalendarSince != nil {
                document.events[index].missingFromCalendarSince = nil
                changed = true
            }
            // Events added before cross-device IDs were saved get theirs now.
            if event.calendarExternalID == nil, let externalID = calendar.externalID(itemID: itemID) {
                document.events[index].calendarExternalID = externalID
                event.calendarExternalID = externalID
                changed = true
            }
            if snapshot.title != event.name {
                document.events[index].name = snapshot.title
                changed = true
            }
            if snapshot.location != event.location {
                document.events[index].location = snapshot.location
                changed = true
            }
            let startDay = Day(date: snapshot.start)
            // A repeating event's snapshot is its first occurrence, so only one-offs take a new date.
            if event.rrule == nil, startDay != event.startDay {
                document.events[index].startDay = startDay
                changed = true
            }
            if !snapshot.isAllDay {
                let parts = Calendar.current.dateComponents([.hour, .minute], from: snapshot.start)
                let time = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
                if time != event.startTime {
                    document.events[index].startTime = time
                    changed = true
                }
            }
        }
        if changed { persist() }
    }

    /// Gives events added before Open in Flyers links existed a link, once.
    /// It waits for a calendar, and tries again next launch if any event fails.
    public func addAppLinksIfNeeded() {
        guard document.appLinksAdded != true, calendar.isReady else { return }
        var allSucceeded = true
        for event in document.events where event.state == .onCalendar {
            guard let itemID = event.calendarItemID else { continue }
            do {
                try calendar.addAppLink(event, itemID: itemID)
            } catch {
                allSucceeded = false
            }
        }
        if allSucceeded {
            document.appLinksAdded = true
            persist()
        }
    }

    /// Flyers used to hold back repeating events on a flyer with three or more of them, for you to
    /// add by hand. Those now go to the calendar like everything else, once.
    public func addHeldScheduleEventsIfNeeded(today: Day = .today) {
        guard document.heldEventsAdded != true else { return }
        let held = document.events.filter { $0.state == .available && $0.rrule != nil && $0.calendarItemID == nil }
        let counts = Dictionary(grouping: held, by: \.flyerID).mapValues(\.count)
        for event in held where (counts[event.flyerID] ?? 0) >= 3 && !event.isOver(today: today) {
            change(event.id) { $0.state = .queued }
        }
        document.heldEventsAdded = true
        flushQueue()
    }

    /// Where a link should land. Nil if the event no longer exists here.
    public func eventForLink(_ url: URL) -> FlyerEvent? {
        guard let id = AppLink.eventID(from: url), let found = event(id: id), !found.isHidden else { return nil }
        return found
    }
}
