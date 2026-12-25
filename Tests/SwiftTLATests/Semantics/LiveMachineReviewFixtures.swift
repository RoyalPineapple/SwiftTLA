import SwiftTLA
import SwiftTLAMacros

// Models from soundness reviews of the app's entry points. Each runs through `Machine.send` and must end in a state the
// check (and TLC) reaches.

/// A seeded generator, so each run picks differently but reproducibly.
struct ReviewSeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
