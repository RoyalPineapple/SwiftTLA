import SwiftTLA
import SwiftTLAMacros

/// A bell with a one-message mailbox.
@TLAModel
struct Bell {
    private(set) var rings = 0

    @Action mutating func ring() {
        rings += 1
    }
}

/// Two presses, each loud (1) or quiet (0), in order.
@TLAModel
struct Desk {
    @Linked(capacity: 1) var bell = Bell()
    private(set) var log: [Int] = []

    /// A press sends to the bell only when it is loud. A quiet press sends nothing.
    @Action mutating func press(@In(0...1) loud: Int) throws {
        try #when(log.count < 2)
        log.append(loud)
        if loud == 1 {
            try $bell.send(.ring)
        }
    }
}

