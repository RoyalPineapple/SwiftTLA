// Written by hand by DESIGN.md's rules from Responder in OneWay.swift.
//   dropped warm, sent: neither leaves in an output.
//   OneWay.swift warmUp(): writes only `warm`, so the step and its call are removed.
//   OneWay.swift sendGo(): `try #when(warm && !sent)` -> both conjuncts dropped; `sent = true` removed; R4: `@Unfair`.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ResponderStandIn {
    @Outputs
    enum Output: Hashable, Sendable {
        case go
    }

    @Action mutating func done() {
    }

    @Process private static func run() async throws {
        try await sendGo()
    }

    @Unfair @Step private mutating func sendGo() throws {
        // OneWay.swift sendGo() original: try #when(warm && !sent)
        outputs.go()
    }
}
