import SwiftUI
import RiskAPI
struct Inventory {}
struct Checkout { @Binding var inventory: Inventory }
struct CheckoutView: View {
    @SwiftUI.Binding var isOpen: Bool
    var body: some View { Toggle("Open", isOn: $isOpen) }
}
