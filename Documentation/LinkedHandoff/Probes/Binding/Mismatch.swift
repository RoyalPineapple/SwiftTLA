import SwiftUI
import ModelAPI
struct Inventory {}
struct Payments {}
struct Endpoint<T> {}
@propertyWrapper struct Linked<T> {
    var wrappedValue: T
    var projectedValue: Endpoint<T> { Endpoint() }
}
@propertyWrapper struct Owned<T> { var wrappedValue: T }
struct Checkout {
    @ModelBinding var inventory: Inventory
    init<Owner>(inventory: KeyPath<Owner,Endpoint<Inventory>>) { self.inventory = Inventory() }
}
struct Warehouse {
    @ModelBinding var inventory: Inventory
    init<Owner>(inventory: KeyPath<Owner,Endpoint<Inventory>>) { self.inventory = Inventory() }
}
struct Store {
    @Linked var inventory = Payments()
    @Owned var checkout = Checkout(inventory: \Self.$inventory)
    @Owned var warehouse = Warehouse(inventory: \Self.$inventory)
}
struct StoreView: View {
    @Binding var isOpen: Bool
    var body: some View { Toggle("Open", isOn: $isOpen) }
}
