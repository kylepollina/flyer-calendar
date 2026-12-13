import FlyersCore
import SwiftUI

extension View {
    /// Asks before deleting events. Set `ids` to ask; it clears when you answer.
    /// Shared by the Mac and iPhone apps.
    func confirmingDelete(_ ids: Binding<[UUID]>, engine: FlyersEngine, perform: @escaping ([UUID]) -> Void) -> some View {
        let names = ids.wrappedValue.compactMap { engine.event(id: $0)?.name }
        let title = names.count == 1 ? "Delete “\(names[0])”?" : "Delete \(ids.wrappedValue.count) events?"
        return confirmationDialog(
            title,
            isPresented: Binding(get: { !ids.wrappedValue.isEmpty }, set: { if !$0 { ids.wrappedValue = [] } }),
            titleVisibility: .visible,
            presenting: ids.wrappedValue
        ) { pending in
            Button(pending.count == 1 ? "Delete Event" : "Delete \(pending.count) Events", role: .destructive) { perform(pending) }
            Button("Cancel", role: .cancel) {}
        } message: { pending in
            Text(pending.count == 1
                 ? "It comes off your calendar too. You can restore it from Past."
                 : "They come off your calendar too. You can restore them from Past.")
        }
    }
}

extension View {
    /// After deleting a photo's last events, offers to delete the photo too. Set `flyers` to ask;
    /// it clears when you answer. Shared by the Mac and iPhone apps.
    func photoDeletePrompt(_ flyers: Binding<[Flyer]>, engine: FlyersEngine) -> some View {
        let count = flyers.wrappedValue.reduce(0) { $0 + $1.allAssetIDs.count }
        let it = count == 1 ? "it" : "them"
        let message = "No other events in Flyers come from \(it)." + (flyers.wrappedValue.contains(where: \.mayBeInLibrary)
            ? " Photos keeps deleted photos in Recently Deleted for 30 days."
            : " Flyers has the only copy, so \(it) can't be recovered.")
        return confirmationDialog(
            count == 1 ? "Delete the photo too?" : "Delete the \(count) photos too?",
            isPresented: Binding(get: { !flyers.wrappedValue.isEmpty }, set: { if !$0 { flyers.wrappedValue = [] } }),
            titleVisibility: .visible
        ) {
            Button(count == 1 ? "Delete Photo" : "Delete Photos", role: .destructive) {
                let ids = flyers.wrappedValue.map(\.id)
                Task { await engine.deletePhotos(of: ids) }
            }
            Button(count == 1 ? "Keep Photo" : "Keep Photos", role: .cancel) {}
        } message: {
            Text(message)
        }
    }
}
