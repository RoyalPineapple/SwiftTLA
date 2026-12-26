import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct LinkedProcedureCheckout {
    @Linked var inventory: Inventory
    private(set) var reserved = false
    private(set) var answered = false

    @Process private mutating func buy() async throws {
        reserved = try await request()
        answered = true
    }

    private mutating func request() async throws -> Bool {
        return try await inventory.reserve()
    }
}

@TLAModel
struct LinkedProcedureWitnessStore {
    @Linked(capacity: 1) var inventory = Inventory()
    @Owned private(set) var checkout = LinkedProcedureCheckout(inventory: \Self.$inventory)

    @Invariant var atomicCompletion: Bool { !checkout.reserved || checkout.answered }
    @Reachable var complete: Bool { checkout.answered && checkout.reserved }
}

@TLAModel
struct UnusedLinkedWitnessStore {
    @Linked(capacity: 1) var inventory = Inventory()
    @Linked(capacity: 1) var spare = Inventory()
    private(set) var reserved = false
    private(set) var answered = false

    @Process private mutating func buy() async throws {
        reserved = try await inventory.reserve()
        answered = true
    }

    @Invariant var atomicCompletion: Bool { !reserved || answered }
    @Reachable var complete: Bool { answered && reserved }
}

@TLAModel
struct ProcedureCheckoutCopies {
    @Linked var inventory = Inventory()
    @Owned private(set) var checkouts: [MemberID<LinkedProcedureCheckout>: LinkedProcedureCheckout] = [:]

    @Action mutating func open(_ id: MemberID<LinkedProcedureCheckout>) throws {
        try #when(checkouts[id] == nil)
        checkouts[id] = LinkedProcedureCheckout(inventory: \Self.$inventory)
    }
}

@TLAModel
struct ForwardingCheckout {
    @Linked var supply: Inventory
    @Owned private(set) var checkout = LinkedProcedureCheckout(inventory: \Self.$supply)
}

@TLAModel
struct ForwardingCheckoutCopies {
    @Linked var inventory = Inventory()
    @Owned private(set) var checkouts: [MemberID<ForwardingCheckout>: ForwardingCheckout] = [:]

    @Action mutating func open(_ id: MemberID<ForwardingCheckout>) throws {
        try #when(checkouts[id] == nil)
        checkouts[id] = ForwardingCheckout(supply: \Self.$inventory)
    }
}
