// Written by hand by DESIGN.md's rules (R1 to R10) from Worker in Stop.swift.
//   dropped slots: never leaves in an output; read only in the `#when` of the process steps (not a public action,
//     so R1 does not keep it).
//   Stop.swift first(): `try #when(pending != 0 && slots > 0)` -> R3 keeps `pending != 0`; R4: the step lost a
//     conjunct, so it is `@Unfair`.
//   Stop.swift second(): the same.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct WorkerStandIn {
    @Outputs
    enum Output: Hashable, Sendable {
        case done(n: Int)
    }

    private(set) var pending = 0

    @Action mutating func job(@In(1...2) n: Int) {
        pending = n
    }

    @Process private static func work() async throws {
        try await first()
        try await second()
    }

    @Unfair @Step private mutating func first() throws {
        try #when(pending != 0) // Stop.swift first() original: pending != 0 && slots > 0
        outputs.done(n: pending)
        pending = 0
    }

    @Unfair @Step private mutating func second() throws {
        try #when(pending != 0) // Stop.swift second() original: pending != 0 && slots > 0
        outputs.done(n: pending)
        pending = 0
    }
}
