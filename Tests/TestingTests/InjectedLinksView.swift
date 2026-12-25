@testable import CheckFixtures
#if canImport(SwiftUI)
import SwiftUI

/// A view that binds to a linked model's state, kept apart from the models so their file imports only SwiftTLA.
struct LinkedStatusView: View {
    @Binding var answered: Bool
    var body: some View { Toggle("Answered", isOn: $answered) }
}
#endif
