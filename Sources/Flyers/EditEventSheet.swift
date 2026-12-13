import FlyersCore
import SwiftUI

/// Editing an event on the Mac, in a sheet over its page.
struct EditEventSheet: View {
    @ObservedObject var engine: FlyersEngine
    let event: FlyerEvent

    var body: some View {
        EventEditor(engine: engine, event: event)
            .frame(width: 440)
    }
}
