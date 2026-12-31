import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct QueryClock {
    private(set) var phase = 0

    @Process private static func run() async throws {
        try await arm()
        while true { try await pulse(2) }
    }

    @Step private mutating func arm() { phase = 1 }
    @Step private mutating func pulse(_ value: Int) throws {
        let chosen = try #oneOf([false, true])
        try #when(chosen)
        phase = value
    }
}

@TLAModel
struct QueryRack {
    @Owned private(set) var clock = QueryClock()
}

@TLAModel
struct QueryPanel {
    @Owned private(set) var rack = QueryRack()
    private(set) var seen = false

    @Action mutating func observe() throws {
        try #when(isEnabled(.action(.pulse)))
        seen = !seen
    }

    @Action mutating func clear() { seen = false }
    @Invariant var tracksSite: Bool { isEnabled(.action(.pulse)) == (rack.clock.phase != 0) }
    @Temporal var pulseStaysEnabled: TemporalProperty {
        .conditional(!seen, then: .alwaysStep(on: isEnabled(.action(.pulse))) { before, after in
            !before && after && !isEnabled(.action(.pulse))
        }, else: .always(true))
    }
    @Reachable var observedSilent: Bool { seen && rack.clock.phase == 2 }
}
