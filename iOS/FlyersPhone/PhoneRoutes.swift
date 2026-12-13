import FlyersCore
import SwiftUI

/// Every page a navigation stack can push. All of them go through the stack's path, so stepping
/// from one to another always lands where you tapped. Mixing pushed views with path values made
/// an event opened from "From This Photo" fall back to that page.
enum PhoneRoute: Hashable {
    case event(UUID)
    /// Every event from one photo, opened from one of them.
    case photoEvents(flyerID: UUID, from: UUID)
}

extension View {
    /// The pages for `PhoneRoute`, for each navigation stack.
    func phoneRoutes(model: PhoneModel, engine: FlyersEngine) -> some View {
        navigationDestination(for: PhoneRoute.self) { route in
            switch route {
            case .event(let id):
                EventDetailView(model: model, engine: engine, eventID: id)
            case .photoEvents(let flyerID, let from):
                PhotoEventsView(model: model, engine: engine, flyerID: flyerID, currentID: from)
            }
        }
    }
}
