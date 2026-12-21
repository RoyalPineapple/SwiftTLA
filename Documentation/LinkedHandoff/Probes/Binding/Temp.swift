import SwiftUI
struct Inventory {}
struct Route<T> {}
@propertyWrapper struct Linked<T> {
    var wrappedValue: T
    var projectedValue: Route<T> { Route() }
}
struct Checkout {
    init(inventory: Route<Inventory>) {}
    init(inventory: KeyPath<Store, Route<Inventory>>) {}
}
struct Store {
    @Linked var inventory = Inventory()
    var checkout = Checkout(inventory: \.$inventory)
}
