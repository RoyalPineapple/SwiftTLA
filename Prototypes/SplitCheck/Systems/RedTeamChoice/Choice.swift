import SwiftTLA
import SwiftTLAMacros

// Attack with `#oneOf` over dropped state. The pantry picks from its shelf, which starts empty: a `#oneOf` over an
// empty array has no successor, so the real pantry cannot take `take` and the cook's message is never accepted.
// The pick only steers an `if`, so the shelf never leaves the pantry and the stand-in drops it; the `if` becomes a
// free choice and the `let` that fed it goes. The stand-in takes every `take`. The harness's guards are only the
// leading `#when`s, of which there are none, so nothing is set aside either: the message just stays at the door.

@TLAModel
struct Pantry {
    @Outputs
    enum Output: Hashable, Sendable {
        case fresh
        case stale
    }

    private(set) var shelf: [Bool] = []

    @Action mutating func take() throws {
        let pick = try #oneOf(shelf)
        if pick {
            outputs.fresh()
        } else {
            outputs.stale()
        }
    }
}

@TLAModel
struct Cook {
    @Linked var pantry = Pantry()
    private(set) var asked = false
    private(set) var answers = 0

    @Action mutating func ask() throws {
        try #when(!asked)
        asked = true
        try $pantry.send(.take)
    }

    @Outputs(of: \Self.$pantry)
    private mutating func pantrySaid(_ output: Pantry.Output) {
        switch output {
        case .fresh: answers = 1
        case .stale: answers = 1
        }
    }
}
