import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct TripleScopeStore {
    @Linked var firstStock = ReducedInventory(debugChangesReserve: true)
    @Linked var secondStock = ReducedInventory(debugChangesReserve: true)
    @Linked var damagedStock = ReducedInventory(debugChangesReserve: true)
    @Owned private(set) var firstBuyer = ReducedCheckout(inventory: \Self.$firstStock)
    @Owned private(set) var secondBuyer = ReducedCheckout(inventory: \Self.$secondStock)
    @Owned private(set) var warehouse = ReducedWarehouse(inventory: \Self.$damagedStock)

    @Reachable var allWin: Bool {
        firstBuyer.answered && firstBuyer.reserved && secondBuyer.answered && secondBuyer.reserved
            && warehouse.answered && warehouse.removed
    }
}
