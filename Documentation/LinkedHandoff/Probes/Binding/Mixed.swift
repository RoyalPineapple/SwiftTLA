import SwiftUI
import MockModels
struct Inventory {}
struct Checkout { @ModelBinding var inventory: Inventory }
struct CheckoutView: View {
    @Binding var isOpen: Bool
    var body: some View { Toggle("Open", isOn: $isOpen) }
}
