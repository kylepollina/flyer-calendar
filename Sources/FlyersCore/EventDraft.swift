import Foundation

/// An event's editable fields, as the edit form holds them. Shared by both apps' edit forms, so
/// they load and save an event the same way.
public struct EventDraft: Equatable, Sendable {
    public var name: String
    public var location: String
    public var link: String
    public var details: String
    /// The day, and the start time when `hasTime` is on.
    public var start: Date
    public var end: Date
    public var hasTime: Bool
    public var hasEndTime: Bool

    public init(_ event: FlyerEvent) {
        name = event.name
        location = event.location ?? ""
        link = event.url ?? ""
        details = event.details ?? ""
        hasTime = event.startTime != nil
        hasEndTime = event.endTime != nil
        let times = CalendarService.times(for: event)
        start = times?.start ?? Date()
        end = times?.end ?? start
    }

    /// Why the link can't be saved, or nil when it's empty or a web address.
    public var linkProblem: String? {
        let trimmed = link.trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && Ingest.normalizedURL(trimmed) == nil ? "Enter a web address, such as example.org" : nil
    }

    /// Writes the fields into the event. An empty name keeps the old one; other empty fields clear.
    public func apply(to event: inout FlyerEvent) {
        let format = { (date: Date) -> String in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        }
        if !name.isEmpty { event.name = name }
        event.startDay = Day(date: start)
        event.startTime = hasTime ? format(start) : nil
        event.endTime = hasTime && hasEndTime ? format(end) : nil
        event.location = location.isEmpty ? nil : location
        event.setMainLink(Ingest.normalizedURL(link.trimmingCharacters(in: .whitespaces)))
        event.details = details.isEmpty ? nil : details
    }
}
