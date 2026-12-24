// Written by hand by DESIGN.md's rules from Middle in Chain.swift. (Under DESIGN.md "Not split at all" this wall goes
// to the full check: the middle holds its own link. The pieces are written to show what they say.)
//   dropped sink: a linked member with no outputs, so nothing it does comes back (as the deli's van is dropped);
//     Chain.swift pass(): `try $sink.send(.take)` removed. This is the catalog's piece A_O1.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct MiddleStandIn {
    @Action mutating func pass() {
    }
}
