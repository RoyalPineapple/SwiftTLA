import SwiftTLA
import SwiftTLAMacros

// Catalog SL9 (soundness/attack-liveness/specs/ReqReply.tla, Cap=1, Max=2): deli-shaped. The counter keeps up to two
// orders out, forever (a fair step). The kitchen answers each "taken" or "sorry" from its private stock, which a van
// refills. The counter's claim: answers keep coming (EveryOrderAnswered == []<><<Answer>>), written with the
// parity trick the harness uses for its door.

@TLAModel
struct Kitchen {
    @Outputs
    enum Call: Hashable, Sendable {
        case taken
        case sorry
    }

    private(set) var stock = 1

    @Action mutating func order() {
        if stock > 0 {
            stock -= 1
            outputs.taken()
        } else {
            outputs.sorry()
        }
    }

    @Process private static func van() async throws {
        while true {
            try await refill()
        }
    }

    @Step private mutating func refill() throws {
        try #when(stock == 0)
        stock = 1
    }
}

@TLAModel
struct Counter {
    @Linked var kitchen = Kitchen()
    private(set) var waiting = 0
    private(set) var answeredParity = false

    @Fair @Action mutating func order() throws {
        try #when(waiting < 2)
        waiting += 1
        try $kitchen.send(.order)
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func kitchenSaid(_ call: Kitchen.Call) {
        switch call {
        case .taken:
            waiting -= 1
            answeredParity = !answeredParity
        case .sorry:
            waiting -= 1
            answeredParity = !answeredParity
        }
    }

    /// EveryOrderAnswered: the parity of answers keeps changing.
    @AlwaysEventually var everyOrderAnswered: TotalMap<Bool, Bool> {
        TotalMap(keys: [false, true]) { parity in answeredParity != parity }
    }
}
