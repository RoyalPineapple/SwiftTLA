import SwiftUI
import MockModels
struct Inventory {}
struct Checkout { @MockModels.Binding var inventory: Inventory }
struct CheckoutView: View {
    @SwiftUI.Binding var isOpen: Bool
    var body: some View { Toggle("Open", isOn: $isOpen) }
}
