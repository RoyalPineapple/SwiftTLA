import SwiftTLA
import SwiftTLAMacros

// Kept apart from Deli.swift: its tickets climb forever, so it has no finite set of states to compare with TLC.

/// The sandwiches are so good that new customers keep coming.
@TLAModel
package struct EndlessDeli {
    private(set) package var nextTicket = 0
    private(set) package var nowServing = 0

    package var waiting: Int { nextTicket - nowServing }

    @Fair @Action package mutating func pay() throws {
        nextTicket += 1
    }

    @Fair @Action package mutating func serve() throws {
        try #when(waiting > 0)
        nowServing += 1
    }

    @Invariant package var nobodyIsServedBeforePaying: Bool { nowServing <= nextTicket }

    @Invariant package var servesInOrder: Bool { nowServing >= previous.nowServing }

    @AlwaysEventually package var staffGetABreak: Bool { waiting == 0 }
}
