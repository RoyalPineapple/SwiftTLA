// Written by hand by DESIGN.md's rules from Kitchen in WaitForVan.swift. (Under DESIGN.md "Not split at all" this
// wall goes to the full check: the kitchen holds its own link, the van. The pieces are written to show what they say.)
//   kept vanCalled: R1, read by the `#when` of the public action `accept`; also written by the van's handler, so the
//     van, its handler and the `send` to it are kept.
//   dropped onHand: tested in branch conditions only.
//   WaitForVan.swift accept(): `if onHand > 0 {` -> `#oneOf`; `if onHand == 0 {` -> `#oneOf`; `onHand -= 1` removed.
//   WaitForVan.swift unload(): `onHand = 1` removed.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct KitchenStandIn {
    @Outputs
    enum Call: Hashable, Sendable {
        case taken
        case sorry
    }

    @Linked var van = Van()
    private(set) var vanCalled = false

    @Action mutating func accept() throws {
        try #when(!vanCalled)
        if try #oneOf([true, false]) { // WaitForVan.swift accept() original: onHand > 0
            if try #oneOf([true, false]) { // WaitForVan.swift accept() original: onHand == 0
                vanCalled = true
                try $van.send(.call)
            }
            outputs.taken()
        } else {
            outputs.sorry()
        }
    }

    @Outputs(of: \Self.$van)
    private mutating func unload(_ arrival: Van.Output) {
        switch arrival {
        case .arrived:
            vanCalled = false
        }
    }
}
