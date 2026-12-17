import FlyersCore
import SwiftUI

struct PhoneSettingsView: View {
    @ObservedObject var model: PhoneModel
    @ObservedObject var engine: FlyersEngine
    @Environment(\.dismiss) private var dismiss
    @State private var isScanningOlderPhotos = false

    private func binding<Value>(_ path: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(get: { engine.document.settings[keyPath: path] }, set: { value in engine.updateSettings { $0[keyPath: path] = value } })
    }

    /// A short list of categories, each with its current value, opening a page of its own, like
    /// iOS Settings. Setup comes back as a row at the top only while something still needs doing.
    var body: some View {
        NavigationStack {
            Form {
                if !model.isSetUp {
                    Section {
                        Button {
                            dismiss()
                            model.isShowingSetup = true
                        } label: {
                            Label("Finish Setting Up", systemImage: "exclamationmark.circle.fill")
                                .symbolRenderingMode(.multicolor)
                                .fontWeight(.semibold)
                        }
                    } footer: {
                        Text("Flyers needs a little more before it can put events on your calendar.")
                    }
                }
                // Same categories, in the same order, as the Mac's Settings.
                Section {
                    SettingsPageRow(title: "Calendar", symbol: "calendar", color: .red, value: calendarName) { calendarSection }
                    SettingsPageRow(title: "Scanning", symbol: "viewfinder", color: .blue, value: model.scansHere ? "On" : "Off") { scanningSection }
                    SettingsPageRow(title: "Reading Flyers", symbol: "text.viewfinder", color: .purple, value: readingValue) {
                        ReaderPicker(engine: engine)
                        if engine.readerChoice != .appleIntelligence {
                            keySection
                            spendingSection
                        }
                    }
                }
                Section {
                    SettingsPageRow(title: "Data", symbol: "externaldrive", color: .orange, value: savedPhotosValue) {
                        DataSection(engine: engine)
                    }
                    SettingsPageRow(title: "Maps", symbol: "map", color: .green, value: mapsApp.title) {
                        Section { MapsAppPicker() }
                    }
                    SettingsPageRow(title: "iCloud Sync", symbol: "icloud", color: .cyan, value: model.cloudSync == nil ? "Off" : "On") {
                        SyncSection(cloudSync: model.cloudSync)
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.fontWeight(.semibold) }
            }
        }
        .sheet(isPresented: $isScanningOlderPhotos) {
            OlderPhotosScan(engine: engine, canScan: model.canScan)
                .presentationDetents([.medium])
        }
    }

    @AppStorage(MapsApp.key) private var mapsApp = MapsApp.system

    private var readingValue: String {
        guard model.canRead else { return "Needs a key" }
        switch engine.readerChoice {
        case .automatic: return "Automatic"
        case .appleIntelligence: return "Apple Intelligence"
        case .claude: return "Claude"
        }
    }

    private var calendarName: String {
        guard model.hasCalendarAccess else { return "No access" }
        let id = engine.document.settings.calendarID
        let calendars = model.calendarService.writableCalendars()
        return calendars.first { $0.id == id }?.label(among: calendars) ?? "Not chosen"
    }

    private var savedPhotosValue: String {
        let count = engine.savedPhotoNames.count
        return count == 0 ? "No photos" : "\(count) \(count == 1 ? "photo" : "photos")"
    }

    private var spendingSection: some View {
        Section {
            LabeledContent("This month", value: engine.spendThisMonth.formatted(.currency(code: "USD").precision(.fractionLength(2...4))))
            Picker("Monthly limit", selection: binding(\.monthlySpendLimit)) {
                Text("$0.50").tag(0.5)
                Text("$1").tag(1.0)
                Text("$5").tag(5.0)
                Text("$20").tag(20.0)
            }
        } header: {
            Text("Spending")
        } footer: {
            Text("Scanning pauses when the limit is reached. This is Flyers' own estimate, so check the Anthropic Console for exact billing.")
        }
    }

    private var calendarSection: some View {
        Section("Calendar") {
            if model.hasCalendarAccess {
                CalendarChooser(model: model, engine: engine)
            } else {
                Button("Allow Access to Calendar") { Task { await model.requestCalendarAccess() } }
            }
            Picker("Alert", selection: binding(\.alertMinutesBefore)) {
                Text("None").tag(0)
                Text("1 hour before").tag(60)
                Text("3 hours before").tag(180)
                Text("1 day before").tag(1440)
                Text("2 days before").tag(2880)
            }
        }
    }

    private var scanningSection: some View {
        Section {
            Toggle("Scan photos on this iPhone", isOn: $model.scansHere)
            if model.scansHere {
                Toggle("Scan screenshots", isOn: binding(\.includeScreenshots))
                Toggle("Delete flyer photos after scanning", isOn: binding(\.removesPhotosFromLibrary))
                Button("Scan Now") { Task { await model.scanNow() } }
                    .disabled(!model.canScan || engine.isScanning)
                Button("Scan Older Photos…") { isScanningOlderPhotos = true }
                    .disabled(engine.isScanning)
            }
            if model.scansHere && !model.hasPhotoAccess {
                Button("Allow Access to Photos") { Task { await model.requestPhotoAccess() } }
            }
            if model.scansHere && !model.canRead {
                Text("Add your Anthropic API key in Reading Flyers to start. A key saved on your Mac shows up here through iCloud Keychain.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Scanning")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.cloudSync == nil
                    ? "Leave this off while Flyers on your Mac is scanning. Until the two sync, each would read the same photos and add the same events to your calendar."
                    : "With sync on, your iPhone and Mac share what they've read, so each photo is read once, by whichever device gets to it first.")
                if model.scansHere { ScanningFooter(settings: engine.document.settings) }
            }
        }
    }

    private var keySection: some View {
        Section {
            if model.hasAPIKey {
                LabeledContent("Key", value: "Saved in your Keychain")
                Button("Remove Key", role: .destructive) { model.removeAPIKey() }
            } else {
                APIKeyField(model: model)
            }
        } header: {
            Text("Anthropic API key")
        } footer: {
            Text("Flyers sends photos that look like flyers to Anthropic's API to read them, using your own key. It syncs to your other devices through iCloud Keychain.")
        }
    }
}

/// Picks the calendar new events go on, or makes one called Flyers.
struct CalendarChooser: View {
    @ObservedObject var model: PhoneModel
    @ObservedObject var engine: FlyersEngine

    var body: some View {
        let calendars = model.calendarService.writableCalendars()
        Picker("Add events to", selection: Binding(
            get: { engine.document.settings.calendarID },
            set: { model.chooseCalendar($0) }
        )) {
            Text("Choose…").tag(String?.none)
            CalendarOptions(calendars: calendars)
        }
        if !calendars.contains(where: { $0.title == CalendarService.defaultCalendarName }) {
            Button("Make a “\(CalendarService.defaultCalendarName)” Calendar") { model.createFlyersCalendar() }
        }
    }
}

/// Checks a key with Anthropic before saving it in the Keychain.
struct APIKeyField: View {
    @ObservedObject var model: PhoneModel
    @State private var key = ""
    @State private var error: String?
    @State private var isChecking = false

    var body: some View {
        SecureField("sk-ant-…", text: $key)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onSubmit(save)
        if let error { Text(error).font(.caption).foregroundStyle(.red) }
        Button(isChecking ? "Checking…" : "Save Key", action: save)
            .disabled(key.isEmpty || isChecking)
    }

    private func save() {
        isChecking = true
        Task {
            error = await model.saveAPIKey(key)
            if error == nil { key = "" }
            isChecking = false
        }
    }
}

/// First run: a welcome with a card per step, over a soft wash of color, like the Mac app.
struct PhoneSetupView: View {
    @ObservedObject var model: PhoneModel
    @ObservedObject var engine: FlyersEngine
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: "calendar.badge.plus")
                            .font(.system(size: 44, weight: .semibold))
                            .foregroundStyle(.tint)
                        Text("Welcome to Flyers").font(.largeTitle.bold())
                        Text("Photograph a flyer, and its events land on your calendar.")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.bottom, 8)

                    if model.cloudSync != nil {
                        SetupStepCard(symbol: "icloud.fill", title: "Synced with your Mac", done: true,
                                      detail: "Flyers your Mac finds show up here through iCloud. Turn on scanning in Settings to read photos on this iPhone too.") {
                            EmptyView()
                        }
                    }
                    if model.needsScanningSetup {
                        SetupStepCard(symbol: "key.fill", title: model.canRead && !model.hasAPIKey ? "Reads with Apple Intelligence" : "Anthropic API key", done: model.canRead,
                                      detail: "Flyers reads flyers with Claude, using your own key. It syncs through iCloud Keychain.") {
                            VStack(alignment: .leading, spacing: 8) { APIKeyField(model: model) }
                                .textFieldStyle(.roundedBorder)
                        }
                        SetupStepCard(symbol: "photo.on.rectangle", title: "Photos", done: model.hasPhotoAccess,
                                      detail: "To look through your new photos for flyers.") {
                            Button("Allow Access") { Task { await model.requestPhotoAccess() } }.glassButton(prominent: true)
                        }
                    }
                    SetupStepCard(symbol: "calendar", title: "Calendar",
                                  done: model.hasCalendarAccess && engine.document.settings.calendarID != nil,
                                  detail: model.cloudSync != nil
                                      ? "To change or delete events in your calendar from this iPhone."
                                      : "To add the events Flyers finds.") {
                        if model.hasCalendarAccess {
                            VStack(alignment: .leading, spacing: 8) { CalendarChooser(model: model, engine: engine) }
                                .pickerStyle(.menu)
                        } else {
                            Button("Allow Access") { Task { await model.requestCalendarAccess() } }.glassButton(prominent: true)
                        }
                    }
                }
                .padding(24)
            }
            .background { SetupBackdrop() }
            .safeAreaInset(edge: .bottom) {
                Button { dismiss() } label: {
                    Text(model.isSetUp ? "Get Started" : "Not Now").font(.headline).frame(maxWidth: .infinity)
                }
                .glassButton(prominent: model.isSetUp)
                .controlSize(.large)
                .padding(.horizontal, 24)
                .padding(.bottom, 8)
            }
        }
    }
}

private struct SetupStepCard<Action: View>: View {
    let symbol: String
    let title: String
    let done: Bool
    let detail: String
    @ViewBuilder let action: () -> Action

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: done ? "checkmark.circle.fill" : symbol)
                        .font(.title2)
                        .foregroundStyle(done ? AnyShapeStyle(.green) : AnyShapeStyle(.tint))
                        .frame(width: 32)
                        .contentTransition(.symbolEffect(.replace))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.headline)
                        Text(detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if !done { action() }
            }
        }
        .animation(.snappy, value: done)
    }
}
