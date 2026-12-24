// Written by hand by DESIGN.md's rules from Store in Replay.swift.
//   kept taken: it leaves in `ack(taken:)`.
//   dropped stock: tested in a branch condition only.
//   Replay.swift job(): `if stock > 0 {` -> `if try #oneOf([true, false]) {` (the branch still writes `taken`).
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct StoreStandIn {
    @Outputs
    enum Output: Hashable, Sendable {
        case ack(taken: Int)
    }

    private(set) var taken = 0

    @Action mutating func job() throws {
        if try #oneOf([true, false]) { // Replay.swift job() original: stock > 0
            taken += 1
        }
        outputs.ack(taken: taken)
    }
}
