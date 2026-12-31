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

@TLAModel
struct MixedStore {
    @Linked(capacity: 2) var inventory = Inventory()
    @Owned private(set) var checkout = Checkout(inventory: \Self.$inventory)
    @Owned private(set) var warehouse = NamedWarehouse(inventory: \Self.$inventory)

    @Invariant var noDoubleAllocation: Bool {
        !(checkout.reserved && warehouse.removed)
    }

    @Invariant var exactlyOneAfterBothAnswers: Bool {
        !(checkout.answered && warehouse.answered) || checkout.reserved != warehouse.removed
    }

    // Each wire is weakly fair and each client's process is fair.
    @Temporal var completed: TemporalProperty { .eventually(checkout.answered && warehouse.answered) }

    @Reachable var checkoutWins: Bool {
        checkout.answered && warehouse.answered && checkout.reserved && !warehouse.removed
    }

    @Reachable var warehouseWins: Bool {
        checkout.answered && warehouse.answered && warehouse.removed && !checkout.reserved
    }
}

@Fair @TLAModel
struct NamedWarehouse {
    @Linked var inventory: Inventory
    private(set) var answered = false
    private(set) var removed = false

    @Process private static func reportDamage() async throws {
        let accepted = try await inventory.remove()
        try await finish(accepted: accepted)
    }

    @Step private mutating func finish(accepted: Bool) {
        removed = accepted
        answered = true
    }

    @Invariant var atomicAnswer: Bool { !removed || answered }
}

@TLAModel
struct TwoCounters {
    @Linked(capacity: 2) var inventory = Inventory()
    @Owned private(set) var first = Checkout(inventory: \Self.$inventory)
    @Owned private(set) var second = Checkout(inventory: \Self.$inventory)

    @Invariant var oneWinner: Bool { !(first.reserved && second.reserved) }
    @Invariant var exactlyOneAfterBothAnswers: Bool {
        !(first.answered && second.answered) || first.reserved != second.reserved
    }
    @Temporal var completed: TemporalProperty { .eventually(first.answered && second.answered) }
    @Reachable var firstWins: Bool { first.answered && second.answered && first.reserved && !second.reserved }
    @Reachable var secondWins: Bool { first.answered && second.answered && !first.reserved && second.reserved }
}

/// Keep the same two directed callers and one reply slot while varying
/// the number of unserved requests the physical recipient can accept.
@TLAModel
struct SingleCounters {
    @Linked var inventory = Inventory()
    @Owned private(set) var first = Checkout(inventory: \Self.$inventory)
    @Owned private(set) var second = Checkout(inventory: \Self.$inventory)

    @Invariant var oneWinner: Bool { !(first.reserved && second.reserved) }
    @Temporal var completed: TemporalProperty { .eventually(first.answered && second.answered) }
}

@TLAModel
struct NarrowCounters {
    @Linked(capacity: 2, outboxCapacity: 1) var inventory = Inventory()
    @Owned private(set) var first = Checkout(inventory: \Self.$inventory)
    @Owned private(set) var second = Checkout(inventory: \Self.$inventory)

    @Invariant var oneWinner: Bool { !(first.reserved && second.reserved) }
    @Temporal var completed: TemporalProperty { .eventually(first.answered && second.answered) }
}

@Fair @TLAModel
struct NamedCheckout {
    @Linked var inventory: Inventory
    private(set) var answered = false
    private(set) var reserved = false

    @Process private static func buy() async throws {
        let accepted = try await inventory.reserve()
        try await finish(accepted: accepted)
    }

    @Step private mutating func finish(accepted: Bool) {
        reserved = accepted
        answered = true
    }

    @Invariant var atomicAnswer: Bool { !reserved || answered }
}

@TLAModel
struct IndependentInventoryStore {
    @Linked var checkoutInventory = Inventory()
    @Linked var warehouseInventory = Inventory()
    @Owned private(set) var checkout = Checkout(inventory: \Self.$checkoutInventory)
    @Owned private(set) var warehouse = NamedCheckout(inventory: \Self.$warehouseInventory)

    @Invariant var untouchedUntilAnswered: Bool {
        (!checkout.reserved || checkout.answered) && (!warehouse.reserved || warehouse.answered)
    }
    @Reachable var bothWin: Bool {
        checkout.answered && warehouse.answered && checkout.reserved && warehouse.reserved
    }
}

@TLAModel
struct MeterService {
    @Outputs enum Output: Hashable, Sendable {
        case measured(value: Int)
    }

    let factor: Int

    @Action mutating func measure(@In(2...4) sample: Int) -> Int {
        let result = sample * factor
        outputs.measured(value: result)
        return result
    }
}

@TLAModel
struct MeterClient {
    @Linked var meter: MeterService
    private(set) var first = 0
    private(set) var firstReceived = false
    private(set) var second = 0
    private(set) var secondReceived = false
    private(set) var finished = false

    @Process private mutating func measureTwice() async throws {
        let sample = 2
        let answer = try await meter.measure(sample: sample)
        first = answer
        firstReceived = true
        if answer == 6 {
            second = try await meter.measure(sample: sample + 1)
        } else {
            second = try await meter.measure(sample: sample + 2)
        }
        secondReceived = true
        finished = true
    }

    @Invariant var atomicCompletion: Bool {
        secondReceived == finished && (!finished || firstReceived) && (finished || second == 0)
    }
}

@TLAModel
struct MeterOwner {
    let factor: Int
    @Linked(capacity: 3) var service: MeterService
    @Owned private(set) var client = MeterClient(meter: \Self.$service)
    private(set) var sum = 0
    private(set) var events = 0

    init(factor: Int) {
        self.factor = factor
        service = MeterService(factor: factor)
    }

    @Outputs(of: \Self.$service)
    private mutating func receive(_ event: MeterService.Output) {
        switch event {
        case .measured(let value):
            sum += value
            events += 1
        }
    }

    @Invariant var orderedReplies: Bool { !client.finished || events == 2 }
    @Invariant var firstReplyCorrect: Bool { !client.firstReceived || client.first == 2 * factor }
    @Reachable var completed: Bool {
        client.finished && client.firstReceived && client.secondReceived && events == 2 &&
            client.first == 2 * factor && client.second == (2 * factor == 6 ? 3 : 4) * factor &&
            sum == client.first + client.second
    }
}
