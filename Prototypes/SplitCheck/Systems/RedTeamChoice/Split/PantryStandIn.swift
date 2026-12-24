// Written by hand by the DESIGN.md rules from Pantry in Choice.swift.
//   dropped shelf: never leaves in an output (`pick` only steers an `if`)
//   Choice.swift:20 `let pick = try #oneOf(shelf)`: reads a dropped field and writes only a local that the next
//     line no longer reads. The rules do not say what happens to it; removed here (keeping it does not compile).
//   Choice.swift:21 `if pick` -> free choice (reads the dropped shelf through `pick`)
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct PantryStandIn {
    @Outputs
    enum Output: Hashable, Sendable {
        case fresh
        case stale
    }

    @Action mutating func take() throws {
        if try #oneOf([true, false]) {  // Choice.swift:21 pick
            outputs.fresh()
        } else {
            outputs.stale()
        }
    }
}
