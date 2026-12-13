import FlyersCore
import SwiftUI

// Settings pieces shared by the Mac and iPhone apps, so both list the same things the same way.

/// A Settings category: a colored icon, its name and its current value, opening a page of its own.
/// Both apps list the same categories in the same order.
struct SettingsPageRow<Page: View>: View {
    let title: String
    let symbol: String
    let color: Color
    let value: String
    @ViewBuilder let page: () -> Page

    var body: some View {
        NavigationLink {
            SettingsPage(title: title, content: page)
        } label: {
            LabeledContent {
                Text(value)
            } label: {
                Label {
                    Text(title)
                } icon: {
                    Image(systemName: symbol)
                        .font(.system(size: iconSize * 0.48, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: iconSize, height: iconSize)
                        .background(color.gradient, in: RoundedRectangle(cornerRadius: iconSize * 0.24, style: .continuous))
                }
            }
        }
    }

    #if os(macOS)
    private let iconSize: CGFloat = 22
    #else
    private let iconSize: CGFloat = 29
    #endif
}

/// One category's page of settings. On the Mac it keeps the same width and wash of color as the
/// list of categories.
private struct SettingsPage<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    @State private var width: CGFloat = 0

    var body: some View {
        Form { content() }
            .formStyle(.grouped)
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #else
            .scrollContentBackground(.hidden)
            .contentMargins(.horizontal, max(0, (width - 640) / 2), for: .scrollContent)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
            .background { SetupBackdrop() }
            #endif
    }
}

/// The choices in a calendar picker: each account's calendars under its name, with their colors,
/// so two calendars called Personal in different accounts can be told apart.
struct CalendarOptions: View {
    let calendars: [CalendarChoice]

    var body: some View {
        ForEach(CalendarChoice.byAccount(calendars), id: \.account) { group in
            Section(group.account.isEmpty ? "Other" : group.account) {
                ForEach(group.calendars) { choice in
                    Label {
                        Text(choice.title)
                    } icon: {
                        Image(platformImage: CalendarDot.image(choice.color))
                    }
                    .tag(String?.some(choice.id))
                }
            }
        }
    }
}

/// A calendar's color as a small dot. Drawn as a picture rather than a tinted symbol, because
/// menus show symbols in plain gray.
enum CalendarDot {
    private static var cache: [[Double]: PlatformImage] = [:]

    static func image(_ rgb: [Double]) -> PlatformImage {
        if let cached = cache[rgb] { return cached }
        let size: CGFloat = 12
        let color = CGColor(srgbRed: rgb[safe: 0], green: rgb[safe: 1], blue: rgb[safe: 2], alpha: 1)
        #if canImport(AppKit)
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            NSColor(cgColor: color)?.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
        image.isTemplate = false
        #else
        let image = UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { context in
            context.cgContext.setFillColor(color)
            context.cgContext.fillEllipse(in: CGRect(x: 1, y: 1, width: size - 2, height: size - 2))
        }
        .withRenderingMode(.alwaysOriginal)
        #endif
        cache[rgb] = image
        return image
    }
}

private extension Array where Element == Double {
    subscript(safe index: Int) -> CGFloat { index < count ? CGFloat(self[index]) : 0.5 }
}

/// Goes back over photos from a span of dates, for flyers photographed before Flyers was set up
/// or while scanning was off. Shows how many photos haven't been read yet before you start.
struct OlderPhotosScan: View {
    @ObservedObject var engine: FlyersEngine
    /// Only false when something else is missing first, like the API key or Photos access.
    var canScan: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var from = Calendar.current.date(byAdding: .month, value: -1, to: Calendar.current.startOfDay(for: Date()))!
    @State private var to = Date()
    @State private var unread: Int?

    /// Through the end of the To day, so photos taken that day count.
    private var span: DateInterval? {
        let start = Calendar.current.startOfDay(for: from)
        guard let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: to)),
              start < end else { return nil }
        return DateInterval(start: start, end: end)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("From", selection: $from, in: ...Date(), displayedComponents: .date)
                    DatePicker("To", selection: $to, in: ...Date(), displayedComponents: .date)
                } footer: {
                    Text(countText)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Scan Older Photos")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Scan") {
                        guard let span else { return }
                        dismiss()
                        Task { await engine.scan(range: span) }
                    }
                    .disabled(!canScan || engine.isScanning || span == nil || unread == 0)
                }
            }
            .task(id: span) {
                unread = nil
                guard let span else { return }
                unread = await engine.unreadPhotoCount(in: span)
            }
        }
        #if os(macOS)
        .frame(width: 380, height: 220)
        #endif
    }

    private var countText: String {
        guard span != nil else { return "Choose a From date before the To date." }
        guard let unread else { return "Counting photos…" }
        switch unread {
        case 0: return "Every photo from these dates has already been checked."
        case 1: return "1 photo to check. Ones that look like flyers are read with your API key."
        default: return "\(unread) photos to check. Ones that look like flyers are read with your API key."
        }
    }
}

/// What Flyers keeps: its copies of flyer photos, old flyers still in your Photos library, and
/// the photos of events that are over.
struct DataSection: View {
    @ObservedObject var engine: FlyersEngine
    /// Deleting from your library needs Photos access.
    var hasPhotoAccess: Bool
    @State private var isDeletingFromLibrary = false
    @State private var isConfirmingPastDelete = false

    var body: some View {
        let saved = engine.savedPhotoNames
        let inLibrary = engine.flyersStillInLibrary
        let past = engine.flyersWithOnlyPastEvents()
        Section {
            LabeledContent("Flyer photos") {
                Text(saved.isEmpty
                    ? "None"
                    : "\(saved.count) · \(ByteCountFormatter.string(fromByteCount: engine.store.photosSize(saved), countStyle: .file))")
            }
            if !inLibrary.isEmpty && hasPhotoAccess {
                LabeledContent {
                    Button(isDeletingFromLibrary ? "Deleting…" : "Delete from Photos") {
                        isDeletingFromLibrary = true
                        Task {
                            await engine.moveOlderPhotosIntoFlyers()
                            isDeletingFromLibrary = false
                        }
                    }
                    .disabled(isDeletingFromLibrary || engine.isScanning)
                } label: {
                    Text("Old flyers still in Photos")
                    Text("\(inLibrary.count) \(inLibrary.count == 1 ? "flyer" : "flyers"), scanned before deleting after scanning was on")
                }
            }
            LabeledContent {
                Button("Delete…", role: .destructive) { isConfirmingPastDelete = true }
                    .disabled(past.isEmpty)
            } label: {
                Text("Photos of past events")
                Text(past.isEmpty
                    ? "None"
                    : "\(past.count) \(past.count == 1 ? "flyer" : "flyers"). Events stay in your list and calendar.")
            }
            .confirmationDialog(
                "Delete the photos of \(past.count) past \(past.count == 1 ? "flyer" : "flyers")?",
                isPresented: $isConfirmingPastDelete,
                titleVisibility: .visible
            ) {
                Button("Delete Photos", role: .destructive) { engine.deleteSavedPhotos(of: past.map(\.id)) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The events and small previews stay. This can't be undone.")
            }
        } header: {
            Text("Data")
        } footer: {
            Text("Flyers keeps its own copy of every flyer photo, so deleting one from Photos never touches its events.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Under the scanning settings, a word about what each choice sends or deletes.
struct ScanningFooter: View {
    let settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if settings.includeScreenshots {
                Text("Screenshots that mention dates are sent to the Anthropic API, and they can include private things like messages.")
            }
            if settings.removesPhotosFromLibrary {
                Text("After each scan, the flyers' original photos go to Recently Deleted in Photos, and Photos asks you to confirm. Flyers keeps its own copy.")
            }
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
