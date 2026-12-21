import SwiftUI
import ModelAPI
struct Inventory {
    var available = true
    mutating func reserve() -> Bool { let accepted = available; available = false; return accepted }
}
struct Endpoint<M> {}
extension Endpoint where M == Inventory {
    func reserve() async throws -> Bool { fatalError() }
}
@propertyWrapper struct Linked<T> {
    var wrappedValue: T
    var projectedValue: Endpoint<T> { Endpoint() }
}
@propertyWrapper struct Owned<T> { var wrappedValue: T }
struct Checkout {
    @Linked var inventory: Inventory
    private static var inventoryPort: Endpoint<Inventory> { fatalError() }
    static func purchase() async throws {
        let accepted = try await inventoryPort.reserve()
        try await finish(accepted: accepted)
    }
    private static func finish(accepted: Bool) async throws { fatalError() }
    init<Owner>(inventory: KeyPath<Owner,Endpoint<Inventory>>) { self.inventory = Inventory() }
}
struct Store {
    @Linked var inventory = Inventory()
    @Owned var checkout = Checkout(inventory: \Self.$inventory)
    @Owned var warehouse = Checkout(inventory: \Self.$inventory)
}
