import AppKit
import FlyersCore
import SwiftUI

struct EditEventSheet: View {
    @ObservedObject var engine: FlyersEngine
    let event: FlyerEvent
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var start = Date()
    @State private var hasTime = false
    @State private var hasEndTime = false
    @State private var end = Date()
    @State private var location = ""
    @State private var link = ""
    @State private var details = ""
    @State private var linkError: String?

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name)
                TextField("Location", text: $location)
            }
            Section {
                DatePicker("Date", selection: $start, displayedComponents: .date)
                Toggle("Has a start time", isOn: $hasTime)
                if hasTime {
                    DatePicker("Start", selection: $start, displayedComponents: .hourAndMinute)
                    Toggle("Has an end time", isOn: $hasEndTime)
                    if hasEndTime {
                        DatePicker("End", selection: $end, displayedComponents: .hourAndMinute)
                    }
                }
            }
            Section {
                TextField("Main link", text: $link)
                if let linkError {
                    Text(linkError).font(.caption).foregroundStyle(.red)
                }
                TextField("Details", text: $details, axis: .vertical).lineLimit(2...5)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", role: .cancel) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save)
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        name = event.name
        location = event.location ?? ""
        link = event.url ?? ""
        details = event.details ?? ""
        hasTime = event.startTime != nil
        hasEndTime = event.endTime != nil
        start = CalendarService.times(for: event)?.start ?? Date()
        end = CalendarService.times(for: event)?.end ?? start
    }

    private func save() {
        let trimmedLink = link.trimmingCharacters(in: .whitespaces)
        let url = Ingest.normalizedURL(trimmedLink)
        if !trimmedLink.isEmpty && url == nil {
            linkError = "Enter a web address, such as example.org"
            return
        }
        let format = { (date: Date) -> String in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        }
        engine.edit(event.id) {
            $0.name = name.isEmpty ? event.name : name
            $0.startDay = Day(date: start)
            $0.startTime = hasTime ? format(start) : nil
            $0.endTime = hasTime && hasEndTime ? format(end) : nil
            $0.location = location.isEmpty ? nil : location
            $0.setMainLink(url)
            $0.details = details.isEmpty ? nil : details
        }
        dismiss()
    }
}
