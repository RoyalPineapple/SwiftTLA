import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct Store {
    @Linked(capacity: 2) var inventory = Inventory()
    @Owned private(set) var checkout = Checkout(inventory: \Self.$inventory)
    @Owned private(set) var warehouse = Warehouse(inventory: \Self.$inventory)

    @Invariant var noDoubleAllocation: Bool {
        !(checkout.reserved && warehouse.removed)
    }

    @Invariant var successRequiresAnswer: Bool {
        (!checkout.reserved || checkout.answered) && (!warehouse.removed || warehouse.answered)
    }

    @Invariant var exactlyOneAfterBothAnswers: Bool {
        !checkout.answered || !warehouse.answered || checkout.reserved != warehouse.removed
    }

    // Both processes start once. Check with fair process turns and wire delivery.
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

@TLAModel
struct Inventory {
    private(set) var available = true

    @Action mutating func reserve() -> Bool {
        let accepted = available
        available = false
        return accepted
    }

    @Action mutating func remove() -> Bool {
        let accepted = available
        available = false
        return accepted
    }
}

@Fair @TLAModel
struct Checkout {
    @Linked var inventory: Inventory
    private(set) var answered = false
    private(set) var reserved = false

    @Process private mutating func buy() async throws {
        reserved = try await inventory.reserve()
        answered = true
    }
}

@Fair @TLAModel
struct Warehouse {
    @Linked var inventory: Inventory
    private(set) var answered = false
    private(set) var removed = false

    @Process private mutating func reportDamage() async throws {
        removed = try await inventory.remove()
        answered = true
    }
}
