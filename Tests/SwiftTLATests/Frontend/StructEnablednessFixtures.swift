import SwiftTLA
import SwiftTLAMacros

/// The only path is 0 --raise(2)--> 2 --next--> 3. The first step has an argument
/// that passes its guard outside the domain and another inside it that fails the guard.
@TLAModel
struct EnablednessCounter {
    private(set) var value = 0

    /// Whether some action can step: each action, asked with each argument in its domain.
    var canMove: Bool { (1...2).contains { target in isEnabled(.action(.raise(to: target))) } || isEnabled(.action(.next)) }

    @TLAName("Raise") @Action mutating func raise(@In(1...2) to target: Int) throws {
        try #when(value == 0 && target > 1)
        value = target
    }

    @TLAName("Finish") @Action mutating func next() throws {
        try #when(value == 2)
        value = 3
    }

    @TLAName("Available") @Invariant var available: Bool {
        canMove == (value != 3)
            && isEnabled(.action(.next)) == (value == 2)
            && isEnabled(.action(.raise(to: 2))) == (value == 0)
            && !isEnabled(.action(.raise(to: 1)))
            && !isEnabled(.action(.raise(to: 3)))
    }

    @TLAName("KeepsFinish") @Temporal var keepsFinish: TemporalProperty {
        .conditional(value == 0, then: .alwaysStep(on: isEnabled(.action(.next))) { before, after in
            !before && after && !isEnabled(.action(.next))
        }, else: .always(true))
    }

    @TLAName("Progress") @Temporal var progress: TemporalProperty {
        .always(canMove || value == 3)
    }
}

@TLAModel
struct EnablednessSignal {
    enum Signal: CaseIterable, Sendable { case ready, waiting }

    private(set) var gate = false

    @TLAName("Accept") @Action mutating func receive(from signal: Signal) throws {
        try #when(signal == .ready && !gate)
        gate = true
    }

    @TLAName("Matches") @Invariant var matches: Bool {
        isEnabled(.action(.receive(from: .ready))) == !gate
            && !isEnabled(.action(.receive(from: .waiting)))
    }
}
