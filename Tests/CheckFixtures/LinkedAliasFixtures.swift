import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct AliasInventory {
    private(set) var available = true

    @TLAName("Reserve")
    @Action mutating func reserve() -> Bool {
        let accepted = available
        available = false
        return accepted
    }
}

@TLAModel
struct AliasClient {
    @Linked var primary: AliasInventory
    @Linked var secondary: AliasInventory
    private(set) var first = false
    private(set) var second = false
    private(set) var finished = false

    @Process private mutating func buy() async throws {
        first = try await secondary.reserve()
        second = try await primary.reserve()
        finished = true
    }
}

@TLAModel
struct DirectAliasOwner {
    @Linked var inventory = AliasInventory()
    @Owned private(set) var buyer = AliasClient(primary: \Self.$inventory, secondary: \Self.$inventory)

    @Invariant var noDoubleAllocation: Bool { !(buyer.first && buyer.second) }
    @Reachable var completed: Bool { buyer.finished && buyer.first && !buyer.second }
}

@TLAModel
struct AliasForwarder {
    @Linked var primary: AliasInventory
    @Linked var secondary: AliasInventory
    @Owned private(set) var buyer = AliasClient(primary: \Self.$primary, secondary: \Self.$secondary)
}

@TLAModel
struct ForwardedAliasOwner {
    @Linked var inventory = AliasInventory()
    @Owned private(set) var shop = AliasForwarder(primary: \Self.$inventory, secondary: \Self.$inventory)

    @Invariant var noDoubleAllocation: Bool { !(shop.buyer.first && shop.buyer.second) }
    @Reachable var completed: Bool { shop.buyer.finished && shop.buyer.first && !shop.buyer.second }
}
