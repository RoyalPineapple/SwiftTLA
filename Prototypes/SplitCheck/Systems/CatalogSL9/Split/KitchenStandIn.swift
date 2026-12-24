// Written by hand by DESIGN.md's rules from Kitchen in ReqReply.swift.
//   dropped stock: tested in a branch condition and a guard only.
//   ReqReply.swift order(): `if stock > 0 {` -> `if try #oneOf([true, false]) {`; `stock -= 1` removed.
//   ReqReply.swift refill(): writes only `stock`, so the step, its call and the process are removed.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct KitchenStandIn {
    @Outputs
    enum Call: Hashable, Sendable {
        case taken
        case sorry
    }

    @Action mutating func order() throws {
        if try #oneOf([true, false]) { // ReqReply.swift order() original: stock > 0
            outputs.taken()
        } else {
            outputs.sorry()
        }
    }
}
