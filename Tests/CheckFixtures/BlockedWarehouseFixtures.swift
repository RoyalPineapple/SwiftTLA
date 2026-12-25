import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct BlockedWarehouseStore {
    @Linked(capacity: 2) var inventory = Inventory()
    @Owned private(set) var checkout = Checkout(inventory: \Self.$inventory)
    @Owned private(set) var warehouse = BlockedWarehouse(inventory: \Self.$inventory)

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

@Fair @TLAModel
struct BlockedWarehouse {
    @Linked var inventory: Inventory
    private(set) var answered = false
    private(set) var removed = false

    @Process private mutating func reportDamage() async throws {
        let result = try await inventory.remove()
        try #when(false)
        removed = result
        answered = true
    }
}
