import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ReserveOnlyCacheParent {
    @Linked var inventory = ReducedInventory(debugChangesReserve: false)
    @Owned private(set) var buyer = ReducedCheckout(inventory: \Self.$inventory)

    @Reachable var completed: Bool { buyer.answered && buyer.reserved }
}

@TLAModel
struct RemoveOnlyCacheParent {
    let debugChangesReserve: Bool
    @Linked var inventory: ReducedInventory
    @Owned private(set) var buyer = ReducedWarehouse(inventory: \Self.$inventory)

    init(debugChangesReserve: Bool) {
        self.debugChangesReserve = debugChangesReserve
        inventory = ReducedInventory(debugChangesReserve: debugChangesReserve)
    }

    @Reachable var completed: Bool { buyer.answered && buyer.removed }
}
