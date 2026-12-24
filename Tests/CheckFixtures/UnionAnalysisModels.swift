import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct UnionInventory {
    private(set) var available = true
    private(set) var lastOperation = 0

    @Action mutating func reserve() -> Bool {
        let granted = available
        available = false
        lastOperation = 1
        return granted
    }

    @Action mutating func remove() -> Bool {
        let granted = available
        available = false
        lastOperation = 2
        return granted
    }

    // No producer calls this. Admitting it would add a fourth state to discovery.
    @Action mutating func restock() -> Bool {
        let changed = !available
        available = true
        lastOperation = 3
        return changed
    }
}

@Fair @TLAModel
struct UnionCheckout {
    @Linked var inventory: UnionInventory
    private(set) var granted = false
    private(set) var answered = false

    @Process private mutating func buy() async throws {
        granted = try await inventory.reserve()
        answered = true
    }
}

@Fair @TLAModel
struct UnionWarehouse {
    @Linked var inventory: UnionInventory
    private(set) var granted = false
    private(set) var answered = false

    @Process private mutating func reportDamage() async throws {
        granted = try await inventory.remove()
        answered = true
    }
}

@TLAModel
struct IndependentUnionStore {
    @Linked(capacity: 2) var first = UnionInventory()
    @Linked(capacity: 2) var second = UnionInventory()
    @Owned private(set) var checkout = UnionCheckout(inventory: \Self.$first)
    @Owned private(set) var warehouse = UnionWarehouse(inventory: \Self.$second)

    @Reachable var bothGranted: Bool { checkout.granted && warehouse.granted }
    @Reachable var anyDenied: Bool {
        (checkout.answered && !checkout.granted) || (warehouse.answered && !warehouse.granted)
    }
}

@TLAModel
struct SharedUnionStore {
    @Linked(capacity: 2) var inventory = UnionInventory()
    @Owned private(set) var checkout = UnionCheckout(inventory: \Self.$inventory)
    @Owned private(set) var warehouse = UnionWarehouse(inventory: \Self.$inventory)

    @Invariant var oneGrantWhenDone: Bool {
        !checkout.answered || !warehouse.answered || checkout.granted != warehouse.granted
    }
    @Reachable var bothGranted: Bool { checkout.granted && warehouse.granted }
    @Reachable var checkoutWins: Bool { checkout.granted && warehouse.answered && !warehouse.granted }
    @Reachable var warehouseWins: Bool { warehouse.granted && checkout.answered && !checkout.granted }
}

@TLAModel
struct IndependentScopedInventoryStore {
    @Linked(capacity: 2) var first = ReducedInventory(debugChangesReserve: true)
    @Linked(capacity: 2) var second = ReducedInventory(debugChangesReserve: true)
    @Owned private(set) var checkout = ReducedCheckout(inventory: \Self.$first)
    @Owned private(set) var warehouse = ReducedWarehouse(inventory: \Self.$second)

    @Reachable var bothGranted: Bool { checkout.answered && warehouse.answered && checkout.reserved && warehouse.removed }
    @Reachable var anyDenied: Bool {
        (checkout.answered && !checkout.reserved) || (warehouse.answered && !warehouse.removed)
    }
}
