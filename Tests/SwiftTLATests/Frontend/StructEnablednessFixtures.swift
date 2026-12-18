import SwiftTLA
import SwiftTLAMacros

/// The only path is 0 --raise(2)--> 2 --next--> 3. The first step has an argument
/// that passes its guard outside the domain and another inside it that fails the guard.
@TLAModel
struct EnablednessCounter {
    private(set) var value = 0

    var canMove: Bool { isEnabled(.next) }

    @TLAName("Raise") @Action mutating func raise(@In(1...2) to target: Int) throws {
        try require(value == 0 && target > 1)
        value = target
    }

    @TLAName("Finish") @Action mutating func next() throws {
        try require(value == 2)
        value = 3
    }

    @TLAName("Available") @Invariant var available: Bool {
        canMove == (value != 3)
            && isEnabled(.action(.next)) == (value == 2)
            && isEnabled(.action(.raise(to: 2))) == (value == 0)
            && !isEnabled(.action(.raise(to: 1)))
            && !isEnabled(.action(.raise(to: 3)))
    }

    @TLAName("Progress") @Temporal var progress: TemporalProperty {
        .always(isEnabled(.next) || value == 3)
    }
}

@TLAModel
struct EnablednessSignal {
    enum Signal: CaseIterable, Sendable { case ready, waiting }

    private(set) var gate = false

    @TLAName("Accept") @Action mutating func receive(from signal: Signal) throws {
        try require(signal == .ready && !gate)
        gate = true
    }

    @TLAName("Matches") @Invariant var matches: Bool {
        isEnabled(.action(.receive(from: .ready))) == !gate
            && !isEnabled(.action(.receive(from: .waiting)))
    }
}
