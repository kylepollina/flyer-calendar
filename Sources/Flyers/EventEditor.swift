import FlyersCore
import SwiftUI

/// The form for editing an event, with Cancel and Save. Shared by the Mac's sheet and the
/// iPhone's, which only differ in how they're presented.
struct EventEditor: View {
    @ObservedObject var engine: FlyersEngine
    let event: FlyerEvent
    @Environment(\.dismiss) private var dismiss
    @State private var draft: EventDraft
    @State private var linkError: String?

    init(engine: FlyersEngine, event: FlyerEvent) {
        self.engine = engine
        self.event = event
        _draft = State(initialValue: EventDraft(event))
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $draft.name)
                TextField("Location", text: $draft.location)
            }
            Section {
                DatePicker("Date", selection: $draft.start, displayedComponents: .date)
                Toggle("Has a start time", isOn: $draft.hasTime.animation())
                if draft.hasTime {
                    DatePicker("Start", selection: $draft.start, displayedComponents: .hourAndMinute)
                    Toggle("Has an end time", isOn: $draft.hasEndTime.animation())
                    if draft.hasEndTime {
                        DatePicker("End", selection: $draft.end, displayedComponents: .hourAndMinute)
                    }
                }
            }
            Section {
                TextField("Main link", text: $draft.link)
                    #if os(iOS)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    #endif
                if let linkError {
                    Text(linkError).font(.caption).foregroundStyle(.red)
                }
                TextField("Details", text: $draft.details, axis: .vertical).lineLimit(detailLines)
            }
        }
        .formStyle(.grouped)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).fontWeight(.semibold) }
        }
    }

    #if os(macOS)
    private let detailLines = 2...5
    #else
    private let detailLines = 3...8
    #endif

    private func save() {
        if let problem = draft.linkProblem {
            linkError = problem
            return
        }
        engine.edit(event.id) { draft.apply(to: &$0) }
        dismiss()
    }
}
