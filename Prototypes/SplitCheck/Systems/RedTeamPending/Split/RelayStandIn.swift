// Written by hand by the DESIGN.md rules from Relay in Pending.swift.
//   dropped sink: a linked member with no outputs; Pending.swift:20 `try $sink.send(.take)` removed
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct RelayStandIn {
    @Action mutating func forward() throws {
    }
}
