// Written by hand by DESIGN.md's rules from Middle in Chain.swift and the wall `@Linked var middle` in Source.
// R5: held `@Linked` with the wall's capacity (1), with its real sink inside; R8: `pass` takes no parameters.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct MiddleHarness {
    @Linked(capacity: 1) var middle = Middle()

    @Action mutating func sendPass() throws {
        try $middle.send(.pass)
    }
}
