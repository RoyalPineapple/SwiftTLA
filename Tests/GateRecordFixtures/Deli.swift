import SwiftTLA
import SwiftTLAMacros

// The deli of "What's true over time" and the README, one model for each step of the walk, written as the chapter
// shows it. We don't take names: the ticket is the customer, and the line is the gap between the two numbers.
// `DeliTests` prints the reports the chapter quotes and checks that they match.

/// Five customers pay, wait and get a sandwich.
@TLAModel
package struct Deli {
    private(set) package var nextTicket = 0
    private(set) package var nowServing = 0

    package var waiting: Int { nextTicket - nowServing }

    @Fair @Action package mutating func pay() throws {
        try #when(nextTicket < 5)
        nextTicket += 1
    }

    @Fair @Action package mutating func serve() throws {
        try #when(waiting > 0)
        nowServing += 1
    }

    @Invariant package var nobodyIsServedBeforePaying: Bool { nowServing <= nextTicket }

    @Invariant package var servesInOrder: Bool { nowServing >= previous.nowServing }

    @Reachable package var everyoneCanGetASandwich: Bool { nowServing == 5 }

    @Eventually package var everyoneGetsASandwich: Bool { nowServing == 5 }

    @AlwaysEventually package var staffGetABreak: Bool { waiting == 0 }
}

/// The deli with one planted bug: after 2 the counter calls 4.
@TLAModel
package struct SkippingDeli {
    private(set) package var nextTicket = 0
    private(set) package var nowServing = 0

    package var waiting: Int { nextTicket - nowServing }

    @Fair @Action package mutating func pay() throws {
        try #when(nextTicket < 5)
        nextTicket += 1
    }

    @Fair @Action package mutating func serve() throws {
        try #when(waiting > 0)
        if nowServing == 2 {
            nowServing = 4
        } else {
            nowServing += 1
        }
    }

    @Invariant package var nobodyIsServedBeforePaying: Bool { nowServing <= nextTicket }

    @Invariant package var servesInOrder: Bool { nowServing >= previous.nowServing }

    @Reachable package var everyoneCanGetASandwich: Bool { nowServing == 5 }

    @Eventually package var everyoneGetsASandwich: Bool { nowServing == 5 }

    @AlwaysEventually package var staffGetABreak: Bool { waiting == 0 }
}

/// There are 150 sandwiches, and the customers keep coming.
@TLAModel
package struct SoldOutDeli {
    private(set) package var nextTicket = 0
    private(set) package var nowServing = 0
    private(set) package var sandwiches = 150

    package var waiting: Int { nextTicket - nowServing }

    @Fair @Action package mutating func pay() throws {
        nextTicket += 1
    }

    @Fair @Action package mutating func serve() throws {
        try #when(waiting > 0 && sandwiches > 0)
        nowServing += 1
        sandwiches -= 1
    }

    @Invariant package var servesInOrder: Bool { nowServing >= previous.nowServing }

    @Invariant package var nobodyPaysForNothing: Bool { waiting <= sandwiches }
}

/// Closing time: when every sandwich left is spoken for, the deli declines the payment.
@TLAModel
package struct ClosingDeli {
    private(set) package var nextTicket = 0
    private(set) package var nowServing = 0
    private(set) package var sandwiches = 150

    package var waiting: Int { nextTicket - nowServing }

    @Fair @Action package mutating func pay() throws {
        try #when(waiting < sandwiches)
        nextTicket += 1
    }

    @Fair @Action package mutating func serve() throws {
        try #when(waiting > 0 && sandwiches > 0)
        nowServing += 1
        sandwiches -= 1
    }

    @Invariant package var servesInOrder: Bool { nowServing >= previous.nowServing }

    @Invariant package var nobodyPaysForNothing: Bool { waiting <= sandwiches }

    @Reachable package var everySandwichIsSold: Bool { sandwiches == 0 }

    @AlwaysEventually package var staffGetABreak: Bool { waiting == 0 }

    @EventuallyAlways package var staffGoHome: Bool { waiting == 0 && sandwiches == 0 }
}
