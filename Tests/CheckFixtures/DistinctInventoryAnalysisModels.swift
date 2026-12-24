import SwiftTLA
import SwiftTLAMacros

@Fair @TLAModel
struct RepeatInventoryBuyer {
    @Linked var inventory: ReducedInventory
    private(set) var first = false
    private(set) var second = false
    private(set) var finished = false

    @Process private mutating func buy() async throws {
        first = try await inventory.reserve()
        second = try await inventory.reserve()
        finished = true
    }
}

@TLAModel
struct DistinctInventoryAnalysisStore {
    let rightDebugChangesReserve: Bool
    @Linked var leftStock = ReducedInventory(debugChangesReserve: false)
    @Linked var rightStock: ReducedInventory
    @Owned private(set) var leftBuyer = RepeatInventoryBuyer(inventory: \Self.$leftStock)
    @Owned private(set) var rightBuyer = RepeatInventoryBuyer(inventory: \Self.$rightStock)

    init(rightDebugChangesReserve: Bool) {
        self.rightDebugChangesReserve = rightDebugChangesReserve
        rightStock = ReducedInventory(debugChangesReserve: rightDebugChangesReserve)
    }

    @Invariant var leftNeverWinsTwice: Bool { !leftBuyer.second }
    @Invariant var finishedBuyersGotFirstAnswer: Bool {
        (!leftBuyer.finished || leftBuyer.first) && (!rightBuyer.finished || rightBuyer.first)
    }
    @Reachable var bothDone: Bool { leftBuyer.finished && rightBuyer.finished && leftBuyer.first && rightBuyer.first }
    @Reachable var rightWinsTwice: Bool {
        leftBuyer.finished && rightBuyer.finished && leftBuyer.first && rightBuyer.first && rightBuyer.second
    }
}
