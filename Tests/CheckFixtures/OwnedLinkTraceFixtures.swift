import SwiftTLA
import SwiftTLAMacros

/// Calls the newest ticket first, so the counter's first-in-first-out claim fails.
@TLAModel
struct MiniKitchen {
    @Outputs enum Call: Hashable, Sendable { case ready(ticket: Bool) }

    private(set) var rail: [Bool] = []

    @Action mutating func accept(ticket: Bool) throws {
        try #when(!rail.contains { other in other == ticket })
        rail.append(ticket)
    }

    @Process private static func cook() async throws {
        while true {
            try await call()
        }
    }

    @Step private mutating func call() throws {
        try #when(!rail.isEmpty)
        let ticket = rail[rail.count - 1]
        rail.remove(at: rail.count - 1)
        outputs.ready(ticket: ticket)
    }
}

/// An owned counter that holds a link to the kitchen its holder owns the link to.
@TLAModel
struct MiniCounter {
    @Outputs enum Output: Hashable, Sendable { case called(ticket: Bool) }

    @Linked var kitchen: MiniKitchen
    private(set) var waiting: [Bool] = []
    private(set) var called: [Bool] = []

    @Action mutating func order(_ ticket: Bool) throws {
        try #when(!waiting.contains { other in other == ticket })
        waiting.append(ticket)
        try $kitchen.send(.accept(ticket: ticket))
    }

    @Action mutating func bag(_ ticket: Bool) {
        called.append(ticket)
        outputs.called(ticket: ticket)
    }
}

@TLAModel
struct MiniDeli {
    @Linked(capacity: 2) var kitchen = MiniKitchen()
    @Owned private(set) var counter = MiniCounter(kitchen: \Self.$kitchen)

    @Action mutating func order(_ ticket: Bool) throws {
        try counter.order(ticket)
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func kitchenSaid(_ call: MiniKitchen.Call) {
        switch call {
        case .ready(let ticket): counter.bag(ticket)
        }
    }

    @Outputs(of: \Self.counter)
    private mutating func counterSaid(_ output: MiniCounter.Output) {}

    @Invariant var firstInFirstOut: Bool {
        counter.called.isEmpty || counter.called[0] == counter.waiting[0]
    }
}
