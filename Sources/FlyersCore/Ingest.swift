import Foundation

/// Turns the model's answer into stored events. No I/O, so every placement rule is testable.
public enum Ingest {
    public static func events(
        from result: ExtractionResult,
        flyerID: UUID,
        takenOn: Day,
        today: Day,
        settings: AppSettings,
        existingFingerprints: Set<String>
    ) -> [FlyerEvent] {
        guard result.isEventFlyer else { return [] }
        var seen = existingFingerprints
        var output: [FlyerEvent] = []

        for extracted in result.events {
            var startDay = extracted.startDate.flatMap(Day.init(iso:))
            var endDay = extracted.endDate.flatMap(Day.init(iso:))
            // The model sometimes guesses the wrong year for a flyer that doesn't print one, which
            // made an upcoming event look long past and dropped it. The year is worked out here.
            var yearUncertain = extracted.yearUncertain == true
            if extracted.rrule == nil, let start = startDay, yearNotPrinted(extracted) {
                let year = likelyYear(start: start, end: endDay, printed: extracted.dateAsPrinted, takenOn: takenOn)
                (startDay, endDay) = (year.start, year.end)
                yearUncertain = year.uncertain || (yearUncertain && !year.fromWeekday)
            }
            // A flyer's earlier dates had passed before you photographed it.
            if extracted.rrule == nil, let startDay, (endDay ?? startDay) < takenOn { continue }

            let fingerprint = FlyerEvent.makeFingerprint(name: extracted.name, startDay: startDay)
            guard seen.insert(fingerprint).inserted else { continue }
            let links = self.links(in: extracted)
            let sponsors = (extracted.sponsors ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }

            var event = FlyerEvent(
                id: UUID(),
                flyerID: flyerID,
                name: displayName(extracted.name),
                datePrinted: extracted.dateAsPrinted,
                startDay: startDay,
                startTime: validTime(extracted.startTime),
                endDay: endDay == startDay ? nil : endDay,
                endTime: validTime(extracted.endTime),
                rrule: extracted.rrule,
                yearInferred: extracted.yearInferred,
                startUncertain: extracted.startUncertain,
                location: extracted.location,
                locationInferred: extracted.locationInferred,
                url: links.first?.url,
                details: extracted.description,
                state: .queued,
                stateBeforeDelete: nil,
                calendarItemID: nil,
                fingerprint: fingerprint,
                problems: [],
                links: links.isEmpty ? nil : links,
                sponsors: sponsors.isEmpty ? nil : sponsors
            )
            event.problems = problems(in: extracted, startDay: startDay)
            event.isNew = true

            // Everything else goes straight to the calendar. Problems, and a reading the model was
            // unsure of, show as a note on the event rather than holding it back.
            // One with no date can't go on a calendar, so it waits for you to add a date.
            if event.isOver(today: today) || startDay == nil {
                event.state = .available
            } else if yearUncertain {
                // A guessed year shouldn't land on your calendar. It waits, listed last, for a look.
                event.state = .needsReview
                event.problems.append("The flyer doesn't say which year. Check the date before adding it.")
            }
            output.append(event)
        }
        // Undated entries next to dated ones are usually parts of an event or a lineup, not events.
        if output.contains(where: { $0.startDay != nil || $0.rrule != nil }) {
            output.removeAll { $0.startDay == nil && $0.rrule == nil }
        }
        return output
    }

    /// A name printed in capitals, as flyers often are, in the capitalization a calendar uses.
    /// Short all-capital words like DJ or NYC stay as they are.
    static func displayName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let letters = trimmed.filter(\.isLetter)
        guard letters.count > 3, letters == letters.uppercased() else { return trimmed }
        let small: Set<String> = ["a", "an", "and", "at", "by", "for", "in", "of", "on", "or", "the", "to", "with", "w"]
        let words = trimmed.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        return words.enumerated().map { index, word in
            let lower = word.lowercased()
            let core = lower.filter(\.isLetter)
            if index > 0 && small.contains(core) { return lower }
            // Short words with no vowels are usually abbreviations.
            if core.count <= 3 && !core.contains(where: "aeiouy".contains) { return word }
            guard let first = lower.firstIndex(where: \.isLetter) else { return lower }
            return lower.replacingCharacters(in: first...first, with: lower[first].uppercased())
        }.joined(separator: " ")
    }

    /// True when the flyer's date doesn't show a year: the model says it filled one in, or the date
    /// as printed has no year in it, such as "Friday December 18" or "11.21".
    static func yearNotPrinted(_ event: ExtractedEvent) -> Bool {
        if event.yearInferred { return true }
        guard let printed = event.dateAsPrinted?.lowercased(), !printed.isEmpty else { return false }
        let patterns = [
            #"\b(19|20)\d{2}\b"#,                 // 2026
            #"[\'’]\d{2}\b"#,                    // '26
            #"\b\d{1,2}[./-]\d{1,2}[./-]\d{2,4}\b"#, // 12/18/26
        ]
        return !patterns.contains { printed.range(of: $0, options: .regularExpression) != nil }
    }

    /// The year a flyer with no year printed is most likely for.
    public struct YearGuess: Equatable {
        public var start: Day
        public var end: Day?
        /// Too far off to tell an early announcement from an old poster, so it waits for a look.
        public var uncertain = false
        /// A weekday printed with the date fit only this year.
        public var fromWeekday = false
    }

    /// For a flyer with no year printed:
    /// 1. This year by default. A date already past is dropped later, unless it ended within about
    ///    two months (a run that's on now still counts).
    /// 2. Next year when this year's date is further back than that and next year's is within about
    ///    four months, such as a January show on a December or October poster.
    /// 3. Next year but marked to check when it's four to eight months away, which could be an early
    ///    announcement or an old poster.
    /// 4. Last year when this year's date is more than eight months away and last year's ended
    ///    recently, such as a December poster still up in January. It's past, so it's dropped.
    /// A weekday printed with the date settles it when exactly one of these years fits.
    static func likelyYear(start: Day, end: Day?, printed: String?, takenOn: Day) -> YearGuess {
        func shifted(to year: Int) -> YearGuess? {
            let shift = year - start.year
            guard let newStart = Day(year: year, month: start.month, day: start.day) else { return nil }
            let newEnd = end.flatMap { Day(year: $0.year + shift, month: $0.month, day: $0.day) }
            if end != nil && newEnd == nil { return nil }
            return YearGuess(start: newStart, end: newEnd)
        }
        let recentlyEnded = takenOn.adding(days: -61)
        func daysAhead(_ guess: YearGuess) -> Int { guess.start.number - takenOn.number }
        func endedRecently(_ guess: YearGuess) -> Bool { (guess.end ?? guess.start) >= recentlyEnded }

        guard let this = shifted(to: takenOn.year) else { return YearGuess(start: start, end: end) }
        let next = shifted(to: takenOn.year + 1)
        let last = shifted(to: takenOn.year - 1)

        if let weekday = printedWeekday(printed) {
            let fitting = [last, this, next].compactMap { $0 }.filter {
                $0.start.weekday == weekday && endedRecently($0) && daysAhead($0) <= 366
            }
            if fitting.count == 1 {
                var guess = fitting[0]
                guess.fromWeekday = true
                return guess
            }
        }
        if endedRecently(this) {
            if daysAhead(this) <= 244 { return this }
            // Most of a year away: last year's, still up, if that one only just ended.
            if let last, endedRecently(last) { return last }
            var unsure = this
            unsure.uncertain = true
            return unsure
        }
        guard let next else { return this }
        switch daysAhead(next) {
        case ...122: return next
        case ...244:
            var unsure = next
            unsure.uncertain = true
            return unsure
        default: return this
        }
    }

    /// Checks that don't depend on the model grading itself.
    public static func problems(in event: ExtractedEvent, startDay: Day?) -> [String] {
        guard let startDay else {
            return [event.startDate == nil ? "No start date on the flyer" : "Couldn't read the date \(event.startDate!)"]
        }
        var problems: [String] = []
        if let printed = printedWeekday(event.dateAsPrinted), printed != startDay.weekday {
            problems.append("The flyer says \(Day.weekdayNames[printed - 1]), but \(startDay.iso) is a \(startDay.weekdayName)")
        }
        if let rule = event.rrule {
            do {
                let recurrence = try Recurrence(rrule: rule)
                if recurrence.nextOccurrence(start: startDay, onOrAfter: startDay) != startDay {
                    problems.append("The repeat rule doesn't land on the start date")
                }
            } catch {
                problems.append("Calendar can't represent this repeat: \(error)")
            }
        }
        if event.startUncertain {
            problems.append("The flyer doesn't say which date comes first")
        }
        return problems
    }

    private static let weekdayWords: [String: Int] = [
        "sun": 1, "sunday": 1, "mon": 2, "monday": 2, "tue": 3, "tues": 3, "tuesday": 3,
        "wed": 4, "weds": 4, "wednesday": 4, "thu": 5, "thur": 5, "thurs": 5, "thursday": 5,
        "fri": 6, "friday": 6, "sat": 7, "saturday": 7,
    ]

    /// The weekday printed in `text`, if it names exactly one.
    public static func printedWeekday(_ text: String?) -> Int? {
        guard let text else { return nil }
        let words = text.lowercased().split { !$0.isLetter }.map(String.init)
        // Plurals count too, as in "Sundays 4-6pm".
        let days = Set(words.compactMap { weekdayWords[$0] ?? ($0.hasSuffix("s") ? weekdayWords[String($0.dropLast())] : nil) })
        return days.count == 1 ? days.first : nil
    }

    private static func validTime(_ text: String?) -> String? {
        guard let text else { return nil }
        let parts = text.split(separator: ":")
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        return String(format: "%02d:%02d", hour, minute)
    }

    /// Safe, distinct links, main one first. An answer from before multiple links has only `url`.
    public static func links(in event: ExtractedEvent) -> [EventLink] {
        var output: [EventLink] = []
        var raw = event.links ?? []
        if let url = event.url { raw.insert(EventLink(label: "Link", url: url), at: 0) }
        for link in raw {
            guard let url = normalizedURL(link.url), !output.contains(where: { $0.url == url }) else { continue }
            let label = link.label.trimmingCharacters(in: .whitespacesAndNewlines)
            output.append(EventLink(label: label.isEmpty ? "Link" : label, url: url))
        }
        return output
    }

    /// Only http and https links are kept, so a flyer can't plant another URL scheme.
    public static func normalizedURL(_ text: String?) -> String? {
        guard var text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              !text.contains(" ") else { return nil }
        if !text.contains("://") {
            guard !text.contains(":") else { return nil }
            text = "https://" + text
        }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host?.isEmpty == false else { return nil }
        return text
    }
}
