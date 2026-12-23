import SwiftTLA
import SwiftTLAMacros

/// Takes numbered orders and cooks them one at a time. Starting to cook is a step of its own that sends nothing, so
/// a kitchen about to start and a kitchen that has started look alike from outside.
@TLAModel
struct PrepKitchen {
    @Outputs
    enum Call: Hashable, Sendable {
        case ready(number: Int)
    }

    private(set) var tickets: [Int] = []
    private(set) var cooking = false

    @Action mutating func accept(@In(1...2) number: Int) throws {
        try #when(!tickets.contains(number))
        tickets.append(number)
    }

    @Process private static func cook() async throws {
        while true {
            try await prepare()
            try await call()
        }
    }

    @Step private mutating func prepare() throws {
        try #when(!tickets.isEmpty)
        cooking = true
    }

    @Step private mutating func call() {
        if cooking {
            outputs.ready(number: tickets[0])
            tickets.remove(at: 0)
            cooking = false
        }
    }
}

/// Sends each order to the kitchen and counts what comes back, up to three.
@TLAModel
struct PrepCounter {
    @Outputs
    enum Bell: Hashable, Sendable {
        case served(number: Int)
    }

    @Linked(capacity: 2) var kitchen = PrepKitchen()

    private(set) var waiting: Set<Int> = []
    private(set) var served = 0

    @Action mutating func order(@In(1...2) _ number: Int) throws {
        try #when(!waiting.contains(number))
        waiting.insert(number)
        try $kitchen.send(.accept(number: number))
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func receive(_ call: PrepKitchen.Call) {
        switch call {
        case .ready(let number):
            waiting.remove(number)
            served = min(served + 1, 3)
            outputs.served(number: number)
        }
    }

    @Invariant var atMostTwoWaiting: Bool { waiting.count <= 2 }
    @Reachable var threeServed: Bool { served == 3 }
}
