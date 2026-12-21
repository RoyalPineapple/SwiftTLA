import SwiftUI
struct Inventory {}
struct Route<T> {}
@propertyWrapper struct Linked<T> {
    var wrappedValue: T
    var projectedValue: Route<T> { Route() }
}
struct Checkout {
    init(inventory: Route<Inventory>) {}
    init<Root>(inventory: KeyPath<Root, Route<Inventory>>) {}
}
struct Store {
    @Linked var inventory = Inventory()
    var checkout = Checkout(inventory: \Self.$inventory)
}
