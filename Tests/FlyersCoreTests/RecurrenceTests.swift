import Foundation
import Testing
@testable import FlyersCore

private func day(_ iso: String) -> Day { Day(iso: iso)! }

@Suite struct RecurrenceTests {
    @Test func weeklyWithEndStopsAfterUntil() throws {
        let rule = try Recurrence(rrule: "FREQ=WEEKLY;BYDAY=FR;UNTIL=20260430")
        let start = day("2026-04-24")
        #expect(rule.nextOccurrence(start: start, onOrAfter: start) == start)
        #expect(rule.nextOccurrence(start: start, onOrAfter: day("2026-04-25")) == nil)
    }

    @Test func untilWithTimeIsAccepted() throws {
        #expect(try Recurrence(rrule: "RRULE:FREQ=WEEKLY;UNTIL=20260430T235959Z").until == day("2026-04-30"))
    }

    @Test func everyOtherWeekSkipsAWeek() throws {
        let rule = try Recurrence(rrule: "FREQ=WEEKLY;INTERVAL=2;BYDAY=SU")
        let start = day("2026-04-19")
        #expect(rule.nextOccurrence(start: start, onOrAfter: day("2026-04-20")) == day("2026-05-03"))
    }

    @Test func firstTuesdayOfTheMonth() throws {
        let rule = try Recurrence(rrule: "FREQ=MONTHLY;BYDAY=1TU")
        let start = day("2026-11-03")
        #expect(rule.nextOccurrence(start: start, onOrAfter: start) == start)
        #expect(rule.nextOccurrence(start: start, onOrAfter: day("2026-11-04")) == day("2026-12-01"))
    }

    @Test func lastFridayOfTheMonth() throws {
        let rule = try Recurrence(rrule: "FREQ=MONTHLY;BYDAY=-1FR")
        let start = day("2026-11-27")
        #expect(rule.nextOccurrence(start: start, onOrAfter: day("2026-11-28")) == day("2026-12-25"))
    }

    @Test func setPositionBecomesAnOrdinal() throws {
        #expect(try Recurrence(rrule: "FREQ=MONTHLY;BYDAY=TU;BYSETPOS=1") == Recurrence(rrule: "FREQ=MONTHLY;BYDAY=1TU"))
    }

    @Test func countLimitsOccurrences() throws {
        let rule = try Recurrence(rrule: "FREQ=WEEKLY;BYDAY=MO;COUNT=2")
        let start = day("2026-11-02")
        #expect(rule.nextOccurrence(start: start, onOrAfter: day("2026-11-09")) == day("2026-11-09"))
        #expect(rule.nextOccurrence(start: start, onOrAfter: day("2026-11-10")) == nil)
    }

    @Test(arguments: ["FREQ=HOURLY", "BYDAY=MO", "FREQ=WEEKLY;BYHOUR=9", "FREQ=WEEKLY;BYDAY=1MO", "nonsense",
                      "FREQ=WEEKLY;COUNT=2;UNTIL=20260101", "FREQ=MONTHLY;BYDAY=MO,TU;BYSETPOS=1"])
    func unsupportedRulesAreRejected(rule: String) {
        #expect(throws: Recurrence.ParseError.self) { try Recurrence(rrule: rule) }
    }
}

@Suite struct IngestTests {
    private let taken = day("2026-04-18")

    private func run(
        _ events: [ExtractedEvent], confidence: Confidence = .high, mode: AddMode = .automatic,
        today: Day? = nil, existing: Set<String> = []
    ) -> [FlyerEvent] {
        var settings = AppSettings()
        settings.addMode = mode
        return Ingest.events(
            from: ExtractionResult(isEventFlyer: true, confidence: confidence, events: events),
            flyerID: UUID(), takenOn: taken, today: today ?? taken, settings: settings, existingFingerprints: existing
        )
    }

    private func read(_ event: ExtractedEvent, takenOn: String) -> [FlyerEvent] {
        Ingest.events(
            from: ExtractionResult(isEventFlyer: true, events: [event]), flyerID: UUID(),
            takenOn: day(takenOn), today: day(takenOn), settings: AppSettings(), existingFingerprints: []
        )
    }

    // A real flyer: "Friday December 18", photographed December 9. Read as last year, it looked
    // long past and was dropped.
    @Test func aFlyerWithNoYearLandsNearestThePhoto() {
        let wrongYear = ExtractedEvent(name: "And Then Some", dateAsPrinted: "Friday December 18 8PM", startDate: "2025-12-18", yearInferred: false)
        #expect(read(wrongYear, takenOn: "2026-12-09").first?.startDay == day("2026-12-18"))
    }

    /// The year chosen for a flyer that printed `printed`, photographed on `taken`, or nil if dropped.
    private func year(_ printed: String, _ date: String, taken: String) -> (Day?, EventState?) {
        let event = read(ExtractedEvent(name: "Show", dateAsPrinted: printed, startDate: date, yearInferred: true), takenOn: taken).first
        return (event?.startDay, event?.state)
    }

    @Test func thisYearUnlessItIsAnEarlyAnnouncementForNextYear() {
        // A December or October poster for January is next year.
        #expect(year("Jan 3", "2026-01-03", taken: "2026-12-09").0 == day("2027-01-03"))
        #expect(year("Jan 15", "2026-01-15", taken: "2026-10-15").0 == day("2027-01-15"))
        // An old poster for a show months ago is dropped, not moved to next year.
        #expect(year("Jan 10", "2026-01-10", taken: "2026-03-20").0 == nil)
        // A run that just ended is this year's, and over.
        #expect(year("11.21", "2027-11-21", taken: "2026-12-09").0 == nil)
        // Coming up soon is this year.
        #expect(year("Aug 20", "2025-08-20", taken: "2026-07-04").0 == day("2026-08-20"))
        // A December poster still up in January is last year's, and over.
        #expect(year("Dec 20", "2026-12-20", taken: "2027-01-10").0 == nil)
    }

    @Test func anEventMonthsAwayNextYearWaitsForALook() {
        let (start, state) = year("Feb 14", "2026-02-14", taken: "2026-09-01")
        #expect(start == day("2027-02-14"))
        #expect(state == .needsReview)
    }

    @Test func aPrintedWeekdayDecidesTheYear() {
        // March 6 is a Friday in 2026 and a Saturday in 2027.
        #expect(year("Saturday, March 6", "2026-03-06", taken: "2026-10-01").0 == day("2027-03-06"))
        #expect(year("Friday, March 6", "2027-03-06", taken: "2026-02-20").0 == day("2026-03-06"))
    }

    @Test func capitalsBecomeCalendarNames() {
        #expect(Ingest.displayName("GRANVILLE ART MART") == "Granville Art Mart")
        #expect(Ingest.displayName("A MIDSUMMER NIGHT'S DREAM") == "A Midsummer Night's Dream")
        #expect(Ingest.displayName("DJ NIGHT AT THE PARK") == "DJ Night at the Park")
        #expect(Ingest.displayName("Sun Club") == "Sun Club")
        #expect(Ingest.displayName("BBQ") == "BBQ")
    }

    @Test func undatedPartsNextToDatedEventsAreDropped() {
        let events = read(ExtractedEvent(name: "Show", startDate: "2026-12-18"), takenOn: "2026-12-09")
            + read(ExtractedEvent(name: "Raffle"), takenOn: "2026-12-09")
        #expect(events.count == 2)  // separate answers keep their own
        let together = Ingest.events(
            from: ExtractionResult(isEventFlyer: true, events: [
                ExtractedEvent(name: "Show", startDate: "2026-12-18"), ExtractedEvent(name: "Raffle"),
            ]),
            flyerID: UUID(), takenOn: day("2026-12-09"), today: day("2026-12-09"), settings: AppSettings(), existingFingerprints: []
        )
        #expect(together.map(\.name) == ["Show"])
    }

    @Test func aPrintedYearIsKept() {
        let printed = ExtractedEvent(name: "Old", dateAsPrinted: "December 18, 2025", startDate: "2025-12-18")
        #expect(read(printed, takenOn: "2026-12-09").isEmpty)
        #expect(!Ingest.yearNotPrinted(ExtractedEvent(name: "x", dateAsPrinted: "12/18/25", startDate: "2025-12-18")))
        #expect(Ingest.yearNotPrinted(ExtractedEvent(name: "x", dateAsPrinted: "FRIDAY DECEMBER 18", startDate: "2025-12-18")))
    }

    @Test func anUnsureYearWaitsToBeChecked() {
        let event = run([ExtractedEvent(name: "Gala", startDate: "2026-09-12", yearInferred: true, yearUncertain: true)]).first
        #expect(event?.state == .needsReview)
        #expect(event?.problems.contains { $0.contains("which year") } == true)
        // A year the model was sure of goes to the calendar as usual.
        #expect(run([ExtractedEvent(name: "Gala", startDate: "2026-09-12", yearInferred: true, yearUncertain: false)]).first?.state == .queued)
    }

    @Test func oneOffGoesToTheCalendar() {
        let events = run([ExtractedEvent(name: "Chess", dateAsPrinted: "Sun 4.26", startDate: "2026-04-26")])
        #expect(events.first?.state == .queued)
    }

    // Nothing is held for review any more. Problems travel with the event as a note.

    @Test func theOldReviewSettingNoLongerHoldsEvents() {
        let events = run([ExtractedEvent(name: "Chess", startDate: "2026-04-26")], mode: .review)
        #expect(events.first?.state == .queued)
    }

    @Test func lowConfidenceStillGoesToTheCalendar() {
        let events = run([ExtractedEvent(name: "Chess", startDate: "2026-04-26")], confidence: .low)
        #expect(events.first?.state == .queued)
    }

    @Test func aWrongPrintedWeekdayGoesToTheCalendarWithANote() {
        let events = run([ExtractedEvent(name: "Chess", dateAsPrinted: "Sat Apr 26", startDate: "2026-04-26")])
        #expect(events.first?.state == .queued)
        #expect(events.first?.problems.first?.contains("Saturday") == true)
    }

    @Test func anEventWithNoDateWaitsOffTheCalendar() {
        let event = run([ExtractedEvent(name: "Chess")]).first
        #expect(event?.state == .available)
        #expect(event?.problems.isEmpty == false)
    }

    @Test func eventsBeforeThePhotoAreDropped() {
        #expect(run([ExtractedEvent(name: "Old", startDate: "2026-04-11")]).isEmpty)
    }

    @Test func eventsAlreadyOverStayOffTheCalendar() {
        let events = run([ExtractedEvent(name: "Chess", startDate: "2026-04-26")], today: day("2026-05-01"))
        #expect(events.first?.state == .available)
    }

    @Test func aSingleRepeatingEventGoesToTheCalendar() {
        let events = run([ExtractedEvent(name: "Chess", startDate: "2026-04-21", rrule: "FREQ=WEEKLY;BYDAY=TU")])
        #expect(events.first?.state == .queued)
    }

    @Test func everyEventOnABusyFlyerGoesToTheCalendar() {
        let events = run([
            ExtractedEvent(name: "A", startDate: "2026-04-20", rrule: "FREQ=WEEKLY;BYDAY=MO"),
            ExtractedEvent(name: "B", startDate: "2026-04-21", rrule: "FREQ=WEEKLY;BYDAY=TU"),
            ExtractedEvent(name: "C", startDate: "2026-04-22", rrule: "FREQ=WEEKLY;BYDAY=WE"),
            ExtractedEvent(name: "Skate", startDate: "2026-04-21"),
        ])
        #expect(events.map(\.state) == [.queued, .queued, .queued, .queued])
    }

    @Test func aRuleThatMissesTheStartIsNoted() {
        let events = run([ExtractedEvent(name: "Chess", startDate: "2026-04-22", rrule: "FREQ=WEEKLY;BYDAY=TU")])
        #expect(events.first?.state == .queued)
        #expect(events.first?.problems.isEmpty == false)
    }

    @Test func anUnsupportedRuleIsNoted() {
        let events = run([ExtractedEvent(name: "Chess", startDate: "2026-04-22", rrule: "FREQ=WEEKLY;BYHOUR=9")])
        #expect(events.first?.state == .queued)
        #expect(events.first?.problems.isEmpty == false)
    }

    @Test func anUncertainStartIsNoted() {
        let events = run([ExtractedEvent(
            name: "Run", startDate: "2026-04-19", rrule: "FREQ=WEEKLY;INTERVAL=2;BYDAY=SU", startUncertain: true
        )])
        #expect(events.first?.state == .queued)
        #expect(events.first?.problems.isEmpty == false)
    }

    @Test func duplicatesAreSkippedHoweverTheyreWritten() {
        let existing = FlyerEvent.makeFingerprint(name: "Chess Club!", startDay: day("2026-04-26"))
        #expect(run([ExtractedEvent(name: "chess club", startDate: "2026-04-26")], existing: [existing]).isEmpty)
    }

    @Test func aFlyerListingAnEventTwiceKeepsOne() {
        let chess = ExtractedEvent(name: "Chess", startDate: "2026-04-26")
        #expect(run([chess, chess]).count == 1)
    }

    @Test func nonFlyersProduceNothing() {
        let events = Ingest.events(
            from: ExtractionResult(isEventFlyer: false, events: [ExtractedEvent(name: "x", startDate: "2026-04-26")]),
            flyerID: UUID(), takenOn: taken, today: taken, settings: AppSettings(), existingFingerprints: []
        )
        #expect(events.isEmpty)
    }

    @Test func linksAreNormalizedAndUnsafeSchemesDropped() {
        #expect(Ingest.normalizedURL("www.seafolklore.org") == "https://www.seafolklore.org")
        #expect(Ingest.normalizedURL("http://a.example/x") == "http://a.example/x")
        #expect(Ingest.normalizedURL("javascript:alert(1)") == nil)
        #expect(Ingest.normalizedURL("file:///etc/passwd") == nil)
        #expect(Ingest.normalizedURL("not a link") == nil)
    }

    @Test func printedWeekdayNeedsExactlyOneDay() {
        #expect(Ingest.printedWeekday("Sat | 4.11") == 7)
        #expect(Ingest.printedWeekday("THURS 7-9 pm") == 5)
        #expect(Ingest.printedWeekday("FRIDAY SATURDAY SUNDAY OCT 9-11") == nil)
        #expect(Ingest.printedWeekday("Saturn Bar, Sunset") == nil)
        #expect(Ingest.printedWeekday("Sundays 4-6pm") == 1)
        #expect(Ingest.printedWeekday("Tuesdays and Thursdays") == nil)
    }
}

@Suite struct LocalFilterTests {
    @Test func flyerTextPasses() {
        #expect(LocalFilter.shouldSend(text: "Chess Club\nSat Nov 14 6pm", codeCount: 0))
        #expect(LocalFilter.shouldSend(text: "Self Defense at Bender Martial Arts 4.11", codeCount: 0))
    }

    @Test func aQRCodeWithSomeTextPasses() {
        #expect(LocalFilter.shouldSend(text: "Crescent Moon Fundraiser", codeCount: 1))
    }

    @Test func littleOrNoTextIsSkipped() {
        #expect(!LocalFilter.shouldSend(text: "", codeCount: 0))
        #expect(!LocalFilter.shouldSend(text: "STOP", codeCount: 1))
    }

    @Test func textWithNoDateCuesIsSkipped() {
        #expect(!LocalFilter.shouldSend(text: "Fresh coffee and pastries baked here", codeCount: 0))
    }
}

@Suite struct ClientParsingTests {
    private func reply(stop: String = "end_turn", text: String) -> Data {
        let body: [String: Any] = [
            "content": [["type": "thinking", "thinking": ""], ["type": "text", "text": text]],
            "stop_reason": stop,
            "usage": ["input_tokens": 1000, "output_tokens": 200],
        ]
        return try! JSONSerialization.data(withJSONObject: body)
    }

    private let answer = #"{"is_event_flyer":true,"confidence":"high","reason":"r","flyers":[{"flyer_title":"T","photos_used":[1],"events":[{"name":"Chess","date_as_printed":null,"start_date":"2026-04-26","start_time":null,"end_date":null,"end_time":null,"year_inferred":false,"rrule":null,"start_uncertain":false,"location":null,"location_inferred":false,"url":null,"description":null}]}]}"#

    @Test func readsTheAnswerPastThinkingBlocks() throws {
        let (result, usage) = try AnthropicClient.parse(data: reply(text: answer), status: 200)
        #expect(result.events.first?.name == "Chess")
        #expect(result.flyerTitle == "T")
        #expect(usage.input == 1000)
    }

    @Test func aRefusalIsPermanent() {
        #expect(throws: ExtractionError.self) { try AnthropicClient.parse(data: reply(stop: "refusal", text: answer), status: 200) }
    }

    @Test func statusCodesMapToErrors() {
        let body = Data(#"{"error":{"message":"nope"}}"#.utf8)
        #expect(throws: ExtractionError.keyRejected) { try AnthropicClient.parse(data: body, status: 401) }
        #expect(throws: ExtractionError.temporary("nope")) { try AnthropicClient.parse(data: body, status: 529) }
        #expect(throws: ExtractionError.permanent("nope")) { try AnthropicClient.parse(data: body, status: 400) }
        let credit = Data(#"{"error":{"message":"Your credit balance is too low"}}"#.utf8)
        #expect(throws: ExtractionError.outOfCredit("Your credit balance is too low")) { try AnthropicClient.parse(data: credit, status: 400) }
    }

    @Test func theRequestCarriesTheSchemaAndNoPhotoMetadata() throws {
        let context = PhotoContext(takenOn: Day(iso: "2026-04-18")!, coordinates: (41.9, -87.6), codes: [
            DetectedCode(value: "https://a.example", xPercent: 10, yPercent: 20),
        ])
        let request = try AnthropicClient.makeRequest(jpegs: [Data([1, 2, 3])], context: context, apiKey: "k")
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        #expect(body["model"] as? String == "claude-haiku-5-5")
        let config = body["output_config"] as! [String: Any]
        #expect((config["format"] as! [String: Any])["type"] as? String == "json_schema")
        #expect(context.promptText.contains("x 10%, y 20%"))
        #expect(context.promptText.contains("41.900, -87.600"))
        #expect(contentTypes(body) == ["image", "text"])
    }

    @Test func severalPhotosAreLabeledAndSentInOrder() throws {
        let context = PhotoContext(takenOn: Day(iso: "2026-04-18")!, coordinates: nil, codesByPhoto: [[], []])
        let request = try AnthropicClient.makeRequest(jpegs: [Data([1]), Data([2])], context: context, apiKey: "k")
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        #expect(contentTypes(body) == ["text", "image", "text", "image", "text"])
    }

    private func contentTypes(_ body: [String: Any]) -> [String] {
        let message = (body["messages"] as! [[String: Any]])[0]
        return (message["content"] as! [[String: Any]]).map { $0["type"] as! String }
    }
}
