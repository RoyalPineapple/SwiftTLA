import SwiftTLA
import SwiftTLAMacros

// Kept apart from Deli.swift: its tickets climb forever, so it has no finite set of states to compare with TLC.

/// The sandwiches are so good that new customers keep coming.
@TLAModel
package struct EndlessDeli {
    /// What the counter hands over: a sandwich, for the ticket it calls.
    @Outputs
    package enum Counter: Hashable, Sendable {
        case sandwich(ticket: Int)
    }

    private(set) package var nextTicket = 0
    private(set) package var nowServing = 0

    package var waiting: Int { nextTicket - nowServing }

    @Fair @Action package mutating func pay() throws {
        nextTicket += 1
    }

    @Process private static func counter() async throws {
        while try await serve() {}
    }

    @Step private mutating func serve() throws -> Bool {
        try #when(waiting > 0)
        outputs.sandwich(ticket: nowServing)
        nowServing += 1
        return true
    }

    @Invariant package var servesInOrder: Bool { nowServing >= previous.nowServing }

    @AlwaysEventually package var lineEmpties: Bool { waiting == 0 }

    @EventuallyAlways package var staffGoHome: Bool { waiting == 0 }
}
