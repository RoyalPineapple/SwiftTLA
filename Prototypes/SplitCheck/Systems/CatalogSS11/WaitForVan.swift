import SwiftTLA
import SwiftTLAMacros

// Catalog SS11 (soundness/round2-cost/twin/premises.cc, bug=waitForVan, composer semantics): the kitchen refuses an
// order while it waits for the van. Made small: one portion on hand, a van that comes in one step, a counter with at
// most two orders out. The second order reaches the kitchen while the van is called: refused.

@TLAModel
struct Van {
    @Outputs
    enum Output: Hashable, Sendable {
        case arrived
    }

    private(set) var called = false

    @Action mutating func call() throws {
        try #when(!called)
        called = true
    }

    @Process private static func drive() async throws {
        while true {
            try await arrive()
        }
    }

    @Step private mutating func arrive() throws {
        try #when(called)
        called = false
        outputs.arrived()
    }
}

@TLAModel
struct Kitchen {
    @Outputs
    enum Call: Hashable, Sendable {
        case taken
        case sorry
    }

    @Linked var van = Van()
    private(set) var onHand = 1
    private(set) var vanCalled = false

    @Action mutating func accept() throws {
        try #when(!vanCalled)
        if onHand > 0 {
            onHand -= 1
            if onHand == 0 {
                vanCalled = true
                try $van.send(.call)
            }
            outputs.taken()
        } else {
            outputs.sorry()
        }
    }

    @Outputs(of: \Self.$van)
    private mutating func unload(_ arrival: Van.Output) {
        switch arrival {
        case .arrived:
            onHand = 1
            vanCalled = false
        }
    }
}

@TLAModel
struct Counter {
    @Linked var kitchen = Kitchen()
    private(set) var out = 0

    @Action mutating func order() throws {
        try #when(out < 2)
        out += 1
        try $kitchen.send(.accept)
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func kitchenSaid(_ call: Kitchen.Call) {
        switch call {
        case .taken: out -= 1
        case .sorry: out -= 1
        }
    }
}
