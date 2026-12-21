import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import Testing

// Each client can request the last unit once.
@Outputs enum CheckoutOut: Hashable, Sendable {
    case reserve
}

@TLAModel(outputs: CheckoutOut.self)
struct Checkout {
    private(set) var requested = false
    private(set) var answered = false
    private(set) var reserved = false

    @Action mutating func buy() throws {
        try #when(!requested)
        requested = true
        outputs.reserve()
    }

    @Action mutating func reservation(accepted: Bool) {
        answered = true
        reserved = accepted
    }
}

@Outputs enum WarehouseOut: Hashable, Sendable {
    case remove
}

@TLAModel(outputs: WarehouseOut.self)
struct Warehouse {
    private(set) var requested = false
    private(set) var answered = false
    private(set) var removed = false

    @Action mutating func reportDamage() throws {
        try #when(!requested)
        requested = true
        outputs.remove()
    }

    @Action mutating func removal(accepted: Bool) {
        answered = true
        removed = accepted
    }
}

@Outputs enum InventoryOut: Hashable, Sendable {
    case reservation(accepted: Bool)
    case removal(accepted: Bool)
}

@TLAModel(outputs: InventoryOut.self)
struct Inventory {
    private(set) var available = true

    @Action mutating func reserve() {
        let accepted = available
        available = false
        outputs.reservation(accepted: accepted)
    }

    @Action mutating func remove() {
        let accepted = available
        available = false
        outputs.removal(accepted: accepted)
    }
}

@TLAModel
struct Store {
    @Owned private(set) var checkout = Checkout()
    @Owned private(set) var warehouse = Warehouse()
    @Linked(capacity: 2) var inventory = Inventory()

    @Action mutating func buy() throws {
        try checkout.buy()
    }

    @Action mutating func reportDamage() throws {
        try warehouse.reportDamage()
    }

    @Outputs(of: \Self.checkout)
    private mutating func checkoutSaid(_ output: CheckoutOut) throws {
        switch output {
        case .reserve: try $inventory.send(.reserve)
        }
    }

    @Outputs(of: \Self.warehouse)
    private mutating func warehouseSaid(_ output: WarehouseOut) throws {
        switch output {
        case .remove: try $inventory.send(.remove)
        }
    }

    @Outputs(of: \Self.$inventory)
    private mutating func inventorySaid(_ output: InventoryOut) {
        switch output {
        case .reservation(let accepted): checkout.reservation(accepted: accepted)
        case .removal(let accepted): warehouse.removal(accepted: accepted)
        }
    }

    @Invariant var noDoubleAllocation: Bool {
        !(checkout.reserved && warehouse.removed)
    }

    @Invariant var answersRequireRequests: Bool {
        (!checkout.answered || checkout.requested) && (!warehouse.answered || warehouse.requested)
    }

    @Invariant var successRequiresAnswer: Bool {
        (!checkout.reserved || checkout.answered) && (!warehouse.removed || warehouse.answered)
    }

    @Invariant var oneWinnerAfterBothReplies: Bool {
        !checkout.answered || !warehouse.answered || checkout.reserved != warehouse.removed
    }

    // External callers may stay idle. Only a submitted request creates an obligation.
    @Temporal var checkoutGetsAnAnswer: TemporalProperty {
        .leadsTo(checkout.requested, checkout.answered)
    }

    @Temporal var warehouseGetsAnAnswer: TemporalProperty {
        .leadsTo(warehouse.requested, warehouse.answered)
    }

    @Reachable var checkoutWins: Bool {
        checkout.answered && warehouse.answered && checkout.reserved && !warehouse.removed
    }

    @Reachable var warehouseWins: Bool {
        checkout.answered && warehouse.answered && warehouse.removed && !checkout.reserved
    }
}

@Test func twoClientsShareTheLastUnit() async throws {
    let report = try await #check(Store.self)
    #expect(report.claims["noDoubleAllocation"] == .held)
    #expect(report.claims["successRequiresAnswer"] == .held)
    #expect(report.claims["answersRequireRequests"] == .held)
    #expect(report.claims["oneWinnerAfterBothReplies"] == .held)
    #expect(report.claims["checkoutGetsAnAnswer"] == .held)
    #expect(report.claims["warehouseGetsAnAnswer"] == .held)
    #expect(report.claims["checkoutWins"] == .reached)
    #expect(report.claims["warehouseWins"] == .reached)
}
