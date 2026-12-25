import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ForwardedRetirementShop {
    @Linked var supplied: Inventory
    @Linked var buyers: [MemberID<Checkout>: Checkout] = [:]
    private(set) var phase = 0

    @Action mutating func add(_ id: MemberID<Checkout>) throws {
        try #when(phase == 0)
        try #when($buyers[id] == nil)
        $buyers.insert(Checkout(inventory: \Self.$supplied), forKey: id)
        phase = 1
    }

    @Action mutating func remove(_ id: MemberID<Checkout>) throws {
        try #when(phase == 1)
        try #when($buyers[id] != nil)
        $buyers.removeValue(forKey: id)
        phase = 2
    }

    @Action mutating func replace(_ id: MemberID<Checkout>) throws {
        try #when(phase == 2)
        try #when($buyers[id] == nil)
        $buyers.insert(Checkout(inventory: \Self.$supplied), forKey: id)
        phase = 3
    }
}

@TLAModel
struct ForwardedRetirementStore {
    @Linked(capacity: 2) var inventory = Inventory()
    @Owned private(set) var shop = ForwardedRetirementShop(supplied: \Self.$inventory)

    @Action mutating func add(_ id: MemberID<Checkout>) throws {
        try shop.add(id)
    }

    @Action mutating func remove(_ id: MemberID<Checkout>) throws {
        try shop.remove(id)
    }

    @Action mutating func replace(_ id: MemberID<Checkout>) throws {
        try shop.replace(id)
    }

    @Reachable var reinserted: Bool { shop.phase == 3 }
}
