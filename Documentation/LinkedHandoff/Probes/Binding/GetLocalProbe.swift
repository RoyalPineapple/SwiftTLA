struct Inventory {
    mutating func reserve() -> Bool { false }
}
struct Checkout {
    private static var inventory: Remote { fatalError() }
    @available(*, unavailable)
    var inventory: Inventory { fatalError() }
    struct Remote {
        func reserve() async throws -> Bool { fatalError() }
    }
    var reserved = false
    mutating func buy() async throws {
        let inventory = Self.inventory
        reserved = try await inventory.reserve()
    }
}
