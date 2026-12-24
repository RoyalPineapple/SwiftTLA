// Written by hand by the DESIGN.md rules from Bell in Outbox.swift.
//   dropped presses: never leaves in an output; tested at Outbox.swift:21 -> `#when` removed,
//     Outbox.swift:22 -> free choice; Outbox.swift:25 `presses += 1` removed
//   dropped announced: never leaves in an output; tested at Outbox.swift:33 -> `#when` removed (liveness fallback),
//     Outbox.swift:34 `announced = true` removed
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct BellStandIn {
    @Outputs
    enum Output: Hashable, Sendable {
        case rang
        case ready
    }

    @Action mutating func press() throws {
        // Outbox.swift:21 try #when(presses < 2) -- removed
        if try #oneOf([true, false]) {  // Outbox.swift:22 presses == 0
            outputs.rang()
        }
    }

    @Process private static func run() async throws {
        try await announce()
    }

    @Step private mutating func announce() throws {
        // Outbox.swift:33 try #when(presses >= 1 && !announced) -- removed
        outputs.ready()
    }
}
