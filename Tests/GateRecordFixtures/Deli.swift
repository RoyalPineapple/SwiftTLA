import SwiftTLA
import SwiftTLAMacros

// The Infinite Deli of the docs and the README, one model for each step of the walk, written as the chapter
// shows it. We don't take names: the ticket is the customer, and the line is the gap between the two numbers.
// `DeliTests` prints the reports the chapter quotes and checks that they match.

/// Five customers pay, wait and get a sandwich. Nothing says the counter has to call anyone.
@TLAModel
package struct Deli {
    /// What the counter hands over: a sandwich, for the ticket it calls.
    @Outputs
    package enum Counter: Hashable, Sendable {
        case sandwich(ticket: Int)
    }
    private(set) package var nextTicket = 0
    private(set) package var nowServing = 0

    package var waiting: Int { nextTicket - nowServing }

    @Action package mutating func pay() throws {
        try #when(nextTicket < 5)
        nextTicket += 1
    }

    @Action package mutating func serve() throws {
        try #when(waiting > 0)
        outputs.sandwich(ticket: nowServing)
        nowServing += 1
    }

    @Invariant package var servesInOrder: Bool { nowServing >= previous.nowServing }

    @Reachable package var everyoneCanGetASandwich: Bool { nowServing == 5 }

    @AlwaysEventually package var lineEmpties: Bool { waiting == 0 }

    @EventuallyAlways package var staffGoHome: Bool { waiting == 0 }
}

/// The same deli, where the counter is the deli's own process, so the runtime keeps it going.
@TLAModel
package struct CounterDeli {
    /// What the counter hands over: a sandwich, for the ticket it calls.
    @Outputs
    package enum Counter: Hashable, Sendable {
        case sandwich(ticket: Int)
    }
    private(set) package var nextTicket = 0
    private(set) package var nowServing = 0

    package var waiting: Int { nextTicket - nowServing }

    @Action package mutating func pay() throws {
        try #when(nextTicket < 5)
        nextTicket += 1
    }

    @Process private static func counter() async throws {
        while try await serve() {}
    }

    @Step private mutating func serve() throws -> Bool {
        try #when(waiting > 0)
        outputs.sandwich(ticket: nowServing)
        nowServing += 1
        return nowServing < 5
    }

    @Invariant package var servesInOrder: Bool { nowServing >= previous.nowServing }

    @Reachable package var everyoneCanGetASandwich: Bool { nowServing == 5 }

    @AlwaysEventually package var lineEmpties: Bool { waiting == 0 }

    @EventuallyAlways package var staffGoHome: Bool { waiting == 0 }
}

/// There are 150 sandwiches, and the customers keep coming.
@TLAModel
package struct SoldOutDeli {
    /// What the counter hands over: a sandwich, for the ticket it calls.
    @Outputs
    package enum Counter: Hashable, Sendable {
        case sandwich(ticket: Int)
    }
    private(set) package var nextTicket = 0
    private(set) package var nowServing = 0
    private(set) package var sandwiches = 150

    package var waiting: Int { nextTicket - nowServing }

    @Fair @Action package mutating func pay() throws {
        nextTicket += 1
    }

    @Process private static func counter() async throws {
        while try await serve() {}
    }

    @Step private mutating func serve() throws -> Bool {
        try #when(waiting > 0 && sandwiches > 0)
        outputs.sandwich(ticket: nowServing)
        nowServing += 1
        sandwiches -= 1
        return true
    }

    @Invariant package var servesInOrder: Bool { nowServing >= previous.nowServing }

    @Invariant package var everyoneWhoPaysGetsASandwich: Bool { waiting <= sandwiches }
}

/// Closing time: when every sandwich left is spoken for, the deli declines the payment.
@TLAModel
package struct ClosingDeli {
    /// What the counter hands over: a sandwich, for the ticket it calls.
    @Outputs
    package enum Counter: Hashable, Sendable {
        case sandwich(ticket: Int)
    }
    private(set) package var nextTicket = 0
    private(set) package var nowServing = 0
    private(set) package var sandwiches = 150

    package var waiting: Int { nextTicket - nowServing }

    @Fair @Action package mutating func pay() throws {
        try #when(waiting < sandwiches)
        nextTicket += 1
    }

    @Process private static func counter() async throws {
        while try await serve() {}
    }

    @Step private mutating func serve() throws -> Bool {
        try #when(waiting > 0 && sandwiches > 0)
        outputs.sandwich(ticket: nowServing)
        nowServing += 1
        sandwiches -= 1
        return sandwiches > 0
    }

    @Invariant package var servesInOrder: Bool { nowServing >= previous.nowServing }

    @Invariant package var everyoneWhoPaysGetsASandwich: Bool { waiting <= sandwiches }

    @Reachable package var everySandwichCanBeSold: Bool { sandwiches == 0 }

    @AlwaysEventually package var lineEmpties: Bool { waiting == 0 }

    @EventuallyAlways package var staffGoHome: Bool { waiting == 0 && sandwiches == 0 }
}
