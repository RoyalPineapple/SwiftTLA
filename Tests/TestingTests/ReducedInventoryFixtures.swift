import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ReducedInventory {
    let debugChangesReserve: Bool
    private(set) var available = true
    private(set) var debug = 0

    @Action mutating func reserve() throws -> Bool {
        let accepted = available || (debugChangesReserve && debug == 1)
        let bit = try #oneOf(0...1)
        available = false
        debug = bit
        return accepted
    }

    @Action mutating func remove() throws -> Bool {
        let accepted = available
        let bit = try #oneOf(0...1)
        available = false
        debug = bit
        return accepted
    }
}

@Fair @TLAModel
struct ReducedCheckout {
    @Linked var inventory: ReducedInventory
    private(set) var reserved = false
    private(set) var answered = false

    @Process private mutating func buy() async throws {
        reserved = try await inventory.reserve()
        answered = true
    }
}

@Fair @TLAModel
struct ReducedWarehouse {
    @Linked var inventory: ReducedInventory
    private(set) var removed = false
    private(set) var answered = false

    @Process private mutating func reportDamage() async throws {
        removed = try await inventory.remove()
        answered = true
    }
}

@TLAModel
struct ReducedInventoryStore {
    @Linked(capacity: 2) var inventory = ReducedInventory(debugChangesReserve: false)
    @Owned private(set) var checkout = ReducedCheckout(inventory: \Self.$inventory)
    @Owned private(set) var warehouse = ReducedWarehouse(inventory: \Self.$inventory)

    @Invariant var noDoubleAllocation: Bool {
        !(checkout.reserved && warehouse.removed)
    }

    @Invariant var successRequiresAnswer: Bool {
        (!checkout.reserved || checkout.answered) && (!warehouse.removed || warehouse.answered)
    }

    @Invariant var exactlyOneAfterBothAnswers: Bool {
        !checkout.answered || !warehouse.answered || checkout.reserved != warehouse.removed
    }

    @Temporal var completed: TemporalProperty {
        .eventually(checkout.answered && warehouse.answered)
    }

    @Reachable var checkoutWins: Bool {
        checkout.answered && warehouse.answered && checkout.reserved && !warehouse.removed
    }

    @Reachable var warehouseWins: Bool {
        checkout.answered && warehouse.answered && warehouse.removed && !checkout.reserved
    }
}

/// The same service and caller declarations, with one different constructor setting.
/// An unavailable service with debug 1 can grant reserve, but remove still returns false.
@TLAModel
struct ObservableInventoryStore {
    @Linked(capacity: 2) var inventory = ReducedInventory(debugChangesReserve: true)
    @Owned private(set) var checkout = ReducedCheckout(inventory: \Self.$inventory)
    @Owned private(set) var warehouse = ReducedWarehouse(inventory: \Self.$inventory)

    @Reachable var bothWin: Bool {
        checkout.answered && warehouse.answered && checkout.reserved && warehouse.removed
    }

    @Reachable var checkoutWins: Bool {
        checkout.answered && warehouse.answered && checkout.reserved && !warehouse.removed
    }

    @Reachable var warehouseWins: Bool {
        checkout.answered && warehouse.answered && warehouse.removed && !checkout.reserved
    }
}
