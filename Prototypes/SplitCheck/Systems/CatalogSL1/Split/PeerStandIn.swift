// Written by hand by DESIGN.md's rules from Peer in MutualWait.swift.
//   dropped heard, sent: neither leaves in an output (`sent` is read only by Peer's own claim, which is not copied).
//   MutualWait.swift go(): `heard = true` removed (the action is now empty).
//   MutualWait.swift sendGo(): `try #when(heard && !sent)` -> both conjuncts dropped (R3); R4: `@Unfair`.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct PeerStandIn {
    @Outputs
    enum Output: Hashable, Sendable {
        case go
    }

    @Action mutating func go() {
    }

    @Process private static func run() async throws {
        try await sendGo()
    }

    @Unfair @Step private mutating func sendGo() throws {
        // MutualWait.swift sendGo() original: try #when(heard && !sent)
        outputs.go()
    }
}
